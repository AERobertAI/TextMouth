import Foundation
import TextMouthParsers

/// The style sheet and the script of the formatted Book content (FR78), as
/// Swift strings: the iPhone app has no `Resources/` folder, and both apps
/// load the same page.
///
/// The script is TextMouth's own. It runs in a content world of its own
/// (`FormattedTextLockdown.world`), where the page's scripts, which never
/// run at all, could not reach it, and it is the only thing in the page that
/// talks to the app.
///
/// A comment in the scripts is written `\#(/* … */)\#`: an interpolation that
/// adds nothing, and no line, so the comment stays here and out of both apps
/// (FU154).
enum FormattedTextScript {
    /// The name of the script's message handler, and of the object the
    /// script's functions hang on in its world.
    static let name = "textmouth" // l10n: no (an identifier in the script)

    /// Keep the same gestures, wrapping, link menu and focus outline on
    /// every page, even one using the publisher's colors and type.
    private static let commonRules = """
    html{-webkit-text-size-adjust:100%;touch-action:manipulation}\
    body{overflow-wrap:break-word}\
    a{-webkit-touch-callout:none}\
    [tabindex]:focus{outline:2px solid Highlight;outline-offset:2px}
    """ // l10n: no (a style sheet)

    /// The system appearance for TextMouth's pages and for a book's
    /// own pages when Use the book's style is off.
    private static let plainRules = """
    :root{color-scheme:light dark}\
    body{margin:0;padding:16px;font:-apple-system-body;line-height:1.5}\
    table{border-collapse:collapse}\
    th,td{border:1px solid GrayText;padding:.25em .5em;vertical-align:top}
    """ // l10n: no (a style sheet)

    /// The page's style sheet.
    ///
    /// - Each block keeps its white space (`pre-wrap`), which the writer's map
    ///   depends on: a single line feed is a character of the text.
    /// - The sentence being spoken has a light background, and the word a
    ///   darker one with a thick underline, so the two differ without color;
    ///   each has a light, a dark, and a higher-contrast form. A highlight
    ///   takes only properties that change no layout, so nothing VoiceOver
    ///   reads moves with it.
    /// - A double tap never zooms (`touch-action`), so on the iPhone each
    ///   of its taps reaches the script as a click.
    /// - Colors are the system's (`color-scheme`), and the font is the
    ///   system's body text, which on the iPhone follows Dynamic Type.
    /// - Previous part and Next part, the buttons at the ends of a long
    ///   chapter's window, are the system's own buttons, in the body's font.
    /// - The book's structure (phase 3): code and a table's cells keep their
    ///   white space as every block does; a quotation is set in from a
    ///   rule, a table's cells are ruled, and code is in the system's
    ///   fixed-width font. A paragraph inside a list's item or a quotation
    ///   stands closer to its neighbors than one of the body. A task's box
    ///   stands beside its words, and its list keeps the bullets: without
    ///   any, WebKit doesn't tell VoiceOver that it is a list.
    /// - A web link (phase 4) has no touch-and-hold menu on the iPhone
    ///   (`-webkit-touch-callout`), as the script gives it no right-click
    ///   menu on the Mac: pressing it, which asks first, is its one way out.
    static let styleSheet = commonRules + plainRules + """
    p,h1,h2,h3,h4,h5,h6,figcaption,pre,th,td{white-space:pre-wrap;margin:0 0 1em}\
    h1,h2,h3,h4,h5,h6{line-height:1.25}\
    figure{margin:0 0 1em;padding-inline-start:.75em;border-inline-start:3px solid GrayText}\
    figcaption{margin:0}\
    ul,ol{margin:0 0 1em;padding-inline-start:1.75em}\
    li>p,li>pre,li>ul,li>ol{margin-bottom:.35em}\
    li>input{float:inline-start;margin:.35em 0 0;margin-inline-end:.5em}\
    blockquote{margin:0 0 1em 0;margin-inline-start:.75em;padding-inline-start:.75em;border-inline-start:2px solid GrayText}\
    blockquote>:last-child{margin-bottom:0}\
    code,pre{font-family:ui-monospace,monospace;font-size:.9em}\
    pre code{font-size:1em}\
    table{margin:0 0 1em}\
    th,td{text-align:start}\
    [role=doc-pagebreak]{display:inline-block;margin:0 .4em;padding:0 .4em;border:1px solid GrayText;\
    border-radius:4px;font:-apple-system-footnote;color:GrayText;white-space:nowrap}\
    body>[role=doc-pagebreak]{display:block;width:max-content;margin:0 auto 1em}\
    button{display:block;margin:0 auto 1em;padding:.4em 1em;font:inherit}
    """ + highlightRules // l10n: no (a style sheet)

    /// The rules of the two highlights, the sentence being spoken and the
    /// word, which the page TextMouth writes and a book's own document
    /// share.
    static let highlightRules = """
    ::highlight(tm-sentence){background-color:rgba(255,204,0,.28)}\
    ::highlight(tm-word){background-color:rgba(255,149,0,.55);text-decoration:underline;text-decoration-thickness:.15em}\
    @media (prefers-color-scheme:dark){\
    ::highlight(tm-sentence){background-color:rgba(255,214,10,.24)}\
    ::highlight(tm-word){background-color:rgba(255,159,10,.5)}}\
    @media (prefers-contrast:more){\
    ::highlight(tm-sentence){background-color:rgba(255,204,0,.5)}\
    ::highlight(tm-word){background-color:rgba(255,149,0,.85);text-decoration-thickness:.2em}}
    """ // l10n: no (a style sheet)

    /// TextMouth's style sheet for a book's own document (phase 5), which
    /// the script adds after the book's own, so it has the last word.
    ///
    /// - An element that holds a word TextMouth speaks, which the book's
    ///   style hides, is shown (`data-tm-shown`, set by the script): the
    ///   book's style never hides what is being read aloud.
    /// - The part of a document that belongs to other chapters is not
    ///   shown (`data-tm-outside`).
    /// - Nothing in the page takes typing or plays: form fields, sound,
    ///   video, and frames are not shown. Previous page and Next page, which
    ///   the script adds, are the only buttons (FR95).
    /// - A picture is never wider than the view.
    /// - With the book's style off (`usesBookStyle` false), the page is set
    ///   as TextMouth's own page is: the system's font and colors.
    /// - With the book's style on, the iPhone's text size is the root's
    ///   (`bookTextSize`).
    static func ownStyleSheet(usesBookStyle: Bool) -> String {
        let bookRules = """
        img,svg{max-width:100%}\
        img{height:auto}\
        input,textarea,select,button:not(#\(previousPartID),#\(nextPartID)),audio,video,iframe,object,embed\
        {display:none!important}\
        #\(previousPartID),#\(nextPartID){display:block;margin:1em auto;padding:.4em 1em;font:inherit}\
        [data-tm-shown]{display:revert!important;visibility:visible!important;opacity:1!important}\
        [data-tm-outside]{display:none!important}
        """ // l10n: no (a style sheet)
        return commonRules + bookRules + (usesBookStyle ? bookTextSize : plainRules) + highlightRules
    }

    /// The text size of a book's own document in the book's style. On the
    /// iPhone the root's font is the system's body text, whose size is the
    /// iPhone's text size (Dynamic Type), as the body's is in TextMouth's
    /// own page, so the book's sizes in `em`, `rem`, or percent follow it;
    /// without it the book keeps the web's fixed size whatever the iPhone's
    /// text size. `:where` gives the rule no weight, so a font the book sets
    /// on its root stands, and the family goes back to the one the root has
    /// without the rule. The Mac's system text keeps one size, and the Mac
    /// adds nothing.
    #if os(iOS)
    static let bookTextSize = ":where(html){font:-apple-system-body;font-family:initial}" // l10n: no (a style sheet)
    #else
    static let bookTextSize = ""
    #endif

    /// The viewport every page names: as wide as the screen, at its own
    /// scale. The iPhone lays a page that names none out 980 pixels wide
    /// and shrinks it to fit, so its text would show at about 40% of its
    /// size. (The Mac ignores it.)
    static let viewport = "width=device-width, initial-scale=1" // l10n: no (markup)

    /// A second script, run as a book's own document starts to load: it
    /// keeps the document out of sight, and so out of VoiceOver's reach,
    /// until `setupAligned` has lined its words up and named its pictures,
    /// and it names TextMouth's `viewport`, which a book's document seldom
    /// names (one the document names comes later and wins). A page
    /// TextMouth wrote (any address outside `/own/`) is left alone.
    static let waitSource = #"""
    (function () {
      'use strict';
      if (location.pathname.indexOf('/own/') !== 0 || !document.documentElement) { return; }
      const xhtml = 'http://www.w3.org/1999/xhtml';
      const style = document.createElementNS(xhtml, 'style');
      \#(/* Both scripts run in the same isolated world. Keep the node itself,
         so the book can use any id, even tm-wait (FU55). */)\#
      window[Symbol.for('textmouth.waitStyle')] = style;
      style.textContent = 'html{visibility:hidden!important}';
      const viewport = document.createElementNS(xhtml, 'meta');
      viewport.setAttribute('name', 'viewport');
      viewport.setAttribute('content', '\#(viewport)');
      document.documentElement.append(style, viewport);
    })();
    """# // l10n: no (a script)

    /// The id of the Previous part button, which stands before the blocks
    /// of a window that does not begin its chapter.
    static let previousPartID = "tm-previous-part" // l10n: no (an element id)

    /// The id of the Next part button, which stands after the blocks of a
    /// window that does not end its chapter.
    static let nextPartID = "tm-next-part" // l10n: no (an element id)

    /// The script. The app calls nine functions of `textmouth` in the
    /// script's world, and the script posts eight kinds of message.
    ///
    /// Functions:
    /// - `setup(map)`: pairs the writer's map (each block's start and length
    ///   in the chapter's reading text, flat) with the page's blocks, and
    ///   checks every length. It answers `{ok: true, blocks, paints}`, or
    ///   `{ok: false, block, expected, found}` at the first block whose text
    ///   is not as long as the map says, which is a bug of the writer's.
    /// - `show(s0, s1, w0, w1, scroll, mark, paintsWord)`: paints the
    ///   sentence `s0..<s1` and, unless `paintsWord` is false, the word
    ///   `w0..<w1` (chapter offsets; an empty range paints nothing), puts
    ///   `aria-current="location"` on the sentence's block when `mark` is
    ///   true and on no block when it is false, and, when `scroll` is true,
    ///   brings the sentence into view if it is not, or the word of one that
    ///   is longer than the view: in each box of a book's page that scrolls
    ///   by itself, and in the window. The
    ///   app marks the block only while the book rests (B58), since the
    ///   iPhone's VoiceOver says "Current location" at each change of the
    ///   mark. It answers the number of the block marked, or -1. Setting and
    ///   removing `aria-current`, only when the block marked changes, are
    ///   the only changes it makes to the document.
    /// - `focusBlock(n, anew)`: gives block `n` keyboard focus, which
    ///   VoiceOver's cursor follows. With `anew` a block that has it gives it
    ///   up first, so that VoiceOver comes back from where a swipe took it,
    ///   which moves no focus on the iPhone. It answers whether the block
    ///   took it.
    /// - `tellOfSwipes(tells)`: with `tells`, gives each plain paragraph
    ///   `role="text"`, and without it takes that role away again. WebKit
    ///   shows the iPhone's VoiceOver a paragraph's texts, never the
    ///   paragraph, and gives none of them focus; with that role VoiceOver is
    ///   on the paragraph itself, which a swipe then gives focus. Its texts
    ///   become one item, so a paragraph that holds a link, a picture, or
    ///   anything else VoiceOver goes to or says by itself stays as it is.
    /// - `state(full)`: what the page holds, for tests and diagnosis: the
    ///   highlights' text, the blocks with `aria-current`, the live regions
    ///   (always none), and the count of document changes other than
    ///   `aria-current`'s; with `full`, each block's tag and text too.
    ///
    /// Functions for a book's own document (phase 5):
    /// - `prepare(options)`: readies the document before its words are
    ///   lined up. With `options.style` false it takes the book's style
    ///   out (style elements, style sheet links, `style` attributes). It
    ///   adds TextMouth's style sheet (`options.css`) last, names the web
    ///   area (`options.name`), gives every picture a name (its own
    ///   description, or `options.picture`), and has a footnote's link say
    ///   what it is (`options.footnote`, with `%@` for the link's text).
    ///   A web archive's pictures and style sheets, which Safari saved by
    ///   the addresses in `options.resources`, are asked of the book by
    ///   their numbers (`options.base` is the address the page was saved
    ///   from). A link within the page stays one where the page has a `base`.
    ///   It answers `{texts, blocks, links, pictures, pictureWords}`: each text node that holds a
    ///   letter or a digit, after a space where one without any, or a line
    ///   break, stands between it and the last in the same block; the number
    ///   of the block element holding each; how many links the page has; and
    ///   for each picture that reading may say, how many of the text nodes
    ///   stand before it and the book's words for it.
    ///   For an XHTML document that is not well formed it answers null.
    /// - `setupAligned(words, map, length, trims, edges, parts, pictures)`: takes
    ///   the alignment (`FormattedTextAlignment.Result`), makes each block of the
    ///   map focusable, has those of `pictures` that no block holds answer a
    ///   press with the numbers after the last block's, shows any element with an
    ///   aligned word that the book's style hides and lets its words be
    ///   selected, hides the parts of the document outside the
    ///   chapter when `trims` is true, and those of the chapter's other
    ///   pages, whose nearest words stand at `edges` (`Result.edges(of:)`),
    ///   adds Previous page and Next page where `parts` has titles for them
    ///   (`previous`, `next`, in `language`), and brings the page into
    ///   sight. It answers as `setup` does, with `shown`, the count of
    ///   elements it showed.
    /// - `goToAnchor(name)`: scrolls to the element a link within the book
    ///   names, by its id or name, and focuses the block that holds it or
    ///   follows it, or the last one; with no name, the page's first block.
    ///   It answers `{found, block}`. A place in a part of the document that
    ///   is not shown, or whose words are, is not found, and `at` says where
    ///   the first words there or after it begin in the page's text (the
    ///   text's length with none). A name no element has gets no `at`.
    /// - `focusLink(n)`: focuses the page's link `n`, which Go Back, or
    ///   Cancel in a web link's question, returns to. It answers whether
    ///   the link took focus.
    ///
    /// Messages, each `{type, block}`:
    /// - `activate`: a block was pressed through accessibility (a click
    ///   whose `detail` is 0, as VoiceOver's press is) or double-clicked
    ///   (`detail` 2).
    /// - `click`: a block was clicked once (`detail` 1). The app takes it for
    ///   a press only where VoiceOver's press, or a tap of a double tap,
    ///   comes as a plain click: on the iPhone. A click on a link inside a
    ///   block is neither: it presses the link, which the page's navigation
    ///   reports to the app, and never plays from the block.
    /// - `focus`: keyboard focus, and so VoiceOver's cursor, came to a block
    ///   (-1 for anything else in the page).
    /// - `linkfocus`: sent after `focus` when the focus is on a link, with
    ///   the link's block: Return then presses the link.
    /// - `blur`: the page lost focus.
    /// - `live`: the page got the keyboard (its window's `focus`). WebKit
    ///   tells a page so a moment after its view became first responder, and
    ///   answers VoiceOver's question about the focus only from then on.
    ///   `block` is the page's clock then, in milliseconds since 1970, for a
    ///   measurement to lay beside the time of VoiceOver's question.
    /// - `scroll`: the person scrolled the page or a box in it (not this
    ///   script), at most once a second.
    /// - `part`: Previous part (`block` -1) or Next part (`block` 1), or
    ///   Previous page or Next page in their place, was pressed, by a click
    ///   of any kind: the buttons are buttons, so VoiceOver's press, a
    ///   click, and a tap all press them.
    /// - `link`: a link was pressed, with the
    ///   link's number in `block`; the navigation it asks for follows, and
    ///   Go Back returns to that link.
    /// - `note`: the preceding link is a generated Markdown footnote.
    ///   Its number names a destination, even in another chapter.
    ///
    /// A right click (or Control-click) on a link shows no menu: the script
    /// cancels the link's `contextmenu`, so no menu offers to open or
    /// download the link without the question, which pressing it asks.
    ///
    /// A text block's words may be several text nodes: a page break parts
    /// them, and WebKit's parser splits a long run of text. The script takes
    /// a block's text to be its text nodes and math readings in order,
    /// without anything hidden from assistive technology (a page number).
    static let source = #"""
    (function () {
      'use strict';
      const handler = window.webkit.messageHandlers.textmouth;
      const post = (type, block) => handler.postMessage({type: type, block: block});

      \#(/* Each block: its element, where its text starts in the chapter, its
         length, and its text nodes with each one's start inside the block. */)\#
      let blocks = [];
      \#(/* The block that has aria-current, or -1. */)\#
      let current = -1;
      \#(/* When this script moved focus, and when it last reported a
         scroll of the person's. */)\#
      let ownScroll = -1000;
      let lastScrollPost = -1000;
      \#(/* Remember where speech moved each view until its scroll event
         arrives. The person may already have moved the same box again. */)\#
      const lastSteps = new Map();
      const scrollPosition = (view) => view === window
        ? [view.scrollX, view.scrollY].join() : [view.scrollLeft, view.scrollTop].join();
      \#(/* Document changes seen: aria-current's, and all others. */)\#
      let currentChanges = 0;
      let otherChanges = 0;

      \#(/* A book's own document (phase 5). `kept` holds its text nodes with
         a letter or a digit, `keptBlock` the number of each one's block
         element, `gaps` a space for each that a space, a mark or a line
         break parts from the one before it in its block ('' for the
         others), and `blockElements` those elements by number, as
         `prepare` found them, with the document's `pictures`. `aligned` is
         null until `setupAligned`, and then holds the words that lined up
         (flat: chapter start, chapter length, page start, page length) and
         each kept node's start in the page's text. `blockNumber` gives a
         block's index by its element. */)\#
      const XHTML = 'http://www.w3.org/1999/xhtml';
      let kept = [];
      let keptBlock = [];
      let gaps = [];
      let blockElements = [];
      let pictures = [];
      let aligned = null;
      const blockNumber = new Map();
      const waitStyle = window[Symbol.for('textmouth.waitStyle')];

      \#(/* The CSS Custom Highlight API (Safari 17.2); without it nothing is
         painted, and aria-current is still set as the app asks. */)\#
      const paints = typeof Highlight === 'function' && typeof CSS !== 'undefined' && !!CSS.highlights;
      const sentence = paints ? new Highlight() : null;
      const word = paints ? new Highlight() : null;
      if (paints) {
        word.priority = 1;
        CSS.highlights.set('tm-sentence', sentence);
        CSS.highlights.set('tm-word', word);
      }

      \#(/* Count a formula by its saved reading. A fraction bar or a power
         has no text node of its own. Keep the math subtree for VoiceOver. */)\#
      function textOf(element) {
        \#(/* TreeWalker visits only descendants. Check the block itself too. */)\#
        if (element.closest('[aria-hidden="true"]')) { return {nodes: [], length: 0}; }
        const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT, {
          acceptNode: (node) => {
            if (node.parentElement.localName === 'math') { return NodeFilter.FILTER_REJECT; }
            if (node.nodeType === Node.TEXT_NODE) { return NodeFilter.FILTER_ACCEPT; }
            if (node.getAttribute('aria-hidden') === 'true') { return NodeFilter.FILTER_REJECT; }
            return node.localName === 'math' ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_SKIP;
          }
        });
        const nodes = [];
        let length = 0;
        for (let node = walker.nextNode(); node; node = walker.nextNode()) {
          const reading = node.localName === 'math' ? (node.getAttribute('alttext') ?? node.textContent) : null;
          nodes.push({node: node, start: length, reading: reading});
          length += (reading ?? node.data).length;
        }
        return {nodes: nodes, length: length};
      }

      function setup(map) {
        blocks = [];
        current = -1;
        const count = map.length / 2;
        for (let index = 0; index < count; index++) {
          const element = document.getElementById('b' + index);
          const expected = map[2 * index + 1];
          const text = element ? textOf(element) : null;
          if (!text || text.length !== expected || text.nodes.length === 0) {
            blocks = [];
            return {ok: false, block: index, expected: expected, found: text ? text.length : -1};
          }
          blocks.push({element: element, start: map[2 * index], length: text.length, nodes: text.nodes});
          listen(element, index);
        }
        if (document.getElementById('b' + count)) {
          \#(/* The page holds a block the map does not. */)\#
          blocks = [];
          return {ok: false, block: count, expected: -1, found: 0};
        }
        hearParts();
        observe();
        return {ok: true, blocks: blocks.length, paints: paints};
      }

      \#(/* Previous part and Next part, where the page has them (the ids are
         `previousPartID` and `nextPartID`). */)\#
      const partIDs = ['tm-previous-part', 'tm-next-part'];
      function hearParts() {
        partIDs.forEach((id, index) => {
          const button = document.getElementById(id);
          if (button) { button.addEventListener('click', () => post('part', index === 0 ? -1 : 1)); }
        });
      }

      \#(/* A listener of its own gives block `index` accessibility's press. */)\#
      function listen(element, index) {
        element.addEventListener('click', (event) => {
          \#(/* A click on a link presses the link, and plays nothing. */)\#
          if (linkOf(event.target)) { return; }
          \#(/* In a book's own document a block may hold another (a list's
             item its paragraph): only the innermost answers. A picture that
             is pressed by itself holds nothing else. */)\#
          if (aligned && index < blocks.length && blockOf(event.target) !== index) { return; }
          \#(/* A press on a summary plays from it, and closes nothing: the
             words after it are read next. */)\#
          if (event.target.closest('summary')?.parentElement.open) { event.preventDefault(); }
          if (event.detail === 0 || event.detail === 2) {
            post('activate', index);
          } else if (event.detail === 1) {
            post('click', index);
          }
        });
      }

      \#(/* Counts the document's changes from here on: aria-current's, and
         all others, of which there must be none. */)\#
      function observe() {
        new MutationObserver((records) => {
          for (const record of records) {
            if (record.type === 'attributes' && record.attributeName === 'aria-current') {
              currentChanges += 1;
            } else {
              otherChanges += 1;
            }
          }
        }).observe(document.documentElement, {attributes: true, childList: true, characterData: true, subtree: true});
      }

      \#(/* ---- A book's own document (phase 5) ---- */)\#

      \#(/* An element's `epub:type` and `role`, in lower case. */)\#
      function typesOf(element) {
        return ((element.getAttribute('epub:type') || '') + ' ' + (element.getAttribute('role') || '')).toLowerCase();
      }

      \#(/* Whether an element stands in a part of the document not shown. */)\#
      const isOut = (element) => element.closest('[data-tm-outside]') !== null;

      \#(/* The element a link within the page names, by id or by name. Of
         several with that name, as where each chapter numbers its notes
         from 1, the first one shown is meant before one in another chapter. */)\#
      function anchorElement(name) {
        if (!name) { return null; }
        const quoted = '="' + CSS.escape(name) + '"]';
        const first = document.getElementById(name) || document.querySelector('[name' + quoted);
        if (!first || !isOut(first)) { return first; }
        const named = Array.from(document.querySelectorAll('[id' + quoted + ',[name' + quoted));
        return named.find((element) => !isOut(element)) || first;
      }

      \#(/* The name after a leading #, even in a link with a literal percent sign. */)\#
      function fragmentName(href) {
        const name = href.slice(1);
        try { return decodeURIComponent(name); } catch (error) { return name; }
      }

      \#(/* Whether a link goes to a footnote: it says so (`noteref`), it goes
         to an element of this page that is a note, or it is a raised
         number or mark with a place to go to. */)\#
      function isNoteLink(link) {
        if (/(^|\s)(noteref|doc-noteref)(\s|$)/.test(typesOf(link))) { return true; }
        const href = link.getAttribute('href') || '';
        const hash = href.indexOf('#');
        if (hash < 0) { return false; }
        if (hash === 0) {
          let target = anchorElement(fragmentName(href));
          for (let depth = 0; target && target.nodeType === 1 && depth < 3; depth++, target = target.parentElement) {
            if (/(footnote|endnote|rearnote)/.test(typesOf(target))) { return true; }
          }
        }
        const text = link.textContent.trim();
        return /^[\[(]?[\d*\u2020\u2021\u00A7]+[\])]?$/.test(text) && (!!link.closest('sup') || !!link.querySelector('sup'));
      }

      \#(/* The first index where a test turns true in a sorted list, or
         the count if it stays false. A second search can resume at low. */)\#
      function firstWhere(count, test, low = 0) {
        let high = count;
        while (low < high) {
          const middle = (low + high) >> 1;
          if (test(middle)) { high = middle; } else { low = middle + 1; }
        }
        return low;
      }

      \#(/* The last entry of `starts` at or before `offset`, or 0 before them all. */)\#
      function lastAtOrBefore(starts, offset) {
        return Math.max(firstWhere(starts.length, i => starts[i] > offset) - 1, 0);
      }

      \#(/* The child of `parent` that is `node` or holds it; null when `node`
         is null or not inside `parent`. */)\#
      function childHolding(parent, node) {
        while (node && node.parentNode !== parent) { node = node.parentNode; }
        return node;
      }

      function prepare(options) {
        \#(/* WebKit shows an XHTML document that is not well formed only up to
           its first error, below a message of its own. */)\#
        if (document.querySelector('parsererror')) { return null; }
        const root = document.documentElement;
        const body = document.body || root;
        \#(/* With the book's style off, nothing of it stays. */)\#
        if (!options.style) {
          document.querySelectorAll('style,link[rel~="stylesheet"]').forEach((element) => {
            if (element !== waitStyle) { element.remove(); }
          });
          document.querySelectorAll('[style]').forEach((element) => element.removeAttribute('style'));
        }
        \#(/* A web archive's own pictures and style sheets: Safari saved each
           by its address, and the page asks the book for it by its number.
           An address the archive does not hold is left as it is, and loads
           nothing. */)\#
        if (options.resources && options.resources.length) {
          const numbers = new Map();
          const spelled = (value, base) => {
            try { return new URL(value, base || undefined).href; } catch (error) { return null; }
          };
          options.resources.forEach((address, number) => {
            const key = spelled(address);
            if (key && !numbers.has(key)) { numbers.set(key, number); }
          });
          const own = (value) => {
            const number = numbers.get(spelled(value, options.base));
            return number === undefined ? null : 'textmouth-page://book/own/web/' + number;
          };
          document.querySelectorAll('img[src]').forEach((image) => {
            const address = own(image.getAttribute('src'));
            if (!address) { return; }
            \#(/* Only the one address the archive holds is asked for. */)\#
            image.removeAttribute('srcset');
            if (image.parentElement && image.parentElement.localName === 'picture') {
              image.parentElement.querySelectorAll('source').forEach((source) => source.remove());
            }
            image.setAttribute('src', address);
          });
          document.querySelectorAll('link[rel~="stylesheet"][href]').forEach((link) => {
            const address = own(link.getAttribute('href'));
            if (address) { link.setAttribute('href', address); }
          });
        }
        \#(/* TextMouth's style sheet, after the book's own. */)\#
        const style = document.createElementNS(XHTML, 'style');
        style.textContent = options.css;
        (document.head || root).appendChild(style);
        root.setAttribute('aria-label', options.name);
        \#(/* VoiceOver takes its voice from the language a page names. One that
           names none is in the book's, and in HTML `xml:lang` alone says
           nothing. The root's own name is in the interface's language. */)\#
        if (!root.hasAttribute('lang') && !body.hasAttribute('lang')) {
          const language = body.getAttribute('xml:lang') || root.getAttribute('xml:lang') || options.language;
          if (language) { body.setAttribute('lang', language); }
        }
        \#(/* A web page saved with a dialog open shuts off the text behind it,
           or holds VoiceOver in the dialog, which nothing here could close.
           One that could be edited would take what is typed for its text. */)\#
        for (const name of ['inert', 'aria-modal', 'contenteditable']) {
          document.querySelectorAll('[' + name + ']').forEach((element) => element.removeAttribute(name));
        }

        \#(/* Every picture has a name: its own description, or "Picture",
           never its file's name. One the book marks as decoration keeps
           its silence. */)\#
        const isDecoration = (element) => element.closest('[aria-hidden="true" i]') !== null
          || /^(presentation|none)$/.test(element.getAttribute('role') || '');
        const nameOf = (element) => (element.getAttribute('aria-label') || '').trim()
          || (element.getAttribute('title') || '').trim();
        \#(/* TextMouth's words among the book's are in the interface's language,
           and say so where the page names one, as in TextMouth's own page. */)\#
        const nameInOurWords = (element, attribute, words) => {
          element.setAttribute(attribute, words);
          if (element.closest('[lang]')) { element.setAttribute('lang', options.ourLanguage); }
        };
        \#(/* Those that reading may say, each with the book's words for it: an
           empty description calls a picture decoration to the reading text. */)\#
        const readable = new Map();
        document.querySelectorAll('img').forEach((image) => {
          if (isDecoration(image)) { return; }
          const words = (image.getAttribute('alt') || '').trim();
          const name = nameOf(image);
          if (words || !image.hasAttribute('alt')) { readable.set(image, words || name); }
          if (words) { return; }
          if (name) { image.setAttribute('alt', name); } else { nameInOurWords(image, 'alt', options.picture); }
        });
        \#(/* A drawing that holds a picture, or no words, is one picture too. */)\#
        document.querySelectorAll('svg').forEach((drawing) => {
          if (drawing.parentElement && drawing.parentElement.closest('svg')) { return; }
          if (isDecoration(drawing) || drawing.getAttribute('role') || nameOf(drawing)) { return; }
          if (!drawing.querySelector('image') && /[\p{L}\p{N}]/u.test(drawing.textContent)) { return; }
          const title = drawing.querySelector('title')?.textContent.trim();
          drawing.setAttribute('role', 'img');
          if (title) { drawing.setAttribute('aria-label', title); } else { nameInOurWords(drawing, 'aria-label', options.picture); }
        });

        \#(/* A footnote's link says what it is: "Footnote 3", not "3". */)\#
        const links = allLinks();
        links.forEach((link) => {
          const text = link.textContent.trim();
          if (text && !link.getAttribute('aria-label') && isNoteLink(link)) {
            nameInOurWords(link, 'aria-label', options.footnote.replace('%@', () => text));
          }
        });
        \#(/* `<base href>` would send a link within the page to the web, or to
           a file the book doesn't have: it goes to its place here (FU146). */)\#
        if (document.querySelector('base[href]')) {
          const here = location.href.split('#')[0];
          links.forEach((link) => {
            const href = link.getAttribute('href').trim();
            if (!href.startsWith('#')) { return; }
            \#(/* A name absent from this document can belong to the page
               the base names. Leave that address for the link to open. */)\#
            const name = fragmentName(href);
            if (/^(top)?$/i.test(name) || anchorElement(name)) { link.setAttribute('href', here + href); }
          });
        }

        \#(/* The text nodes with a letter or a digit, each with its block:
           the nearest element around it that is not set inside a line. The
           reading text runs on through a large first letter that the book
           sets afloat, and a page's number that it places in the margin, so
           they are their paragraph's, though WebKit calls them blocks. */)\#
        kept = [];
        keptBlock = [];
        blockElements = [];
        pictures = [];
        aligned = null;
        const displays = new Map();
        const lineNames = /^(a|abbr|b|big|cite|em|font|i|small|span|strong|sub|sup|u)$/;
        \#(/* The tags that part the reading text's paragraphs. Each is a block
           also where the book sets it in a line, as the items of a menu. */)\#
        const parting = 'p,div,section,article,main,aside,header,footer,nav,hgroup,h1,h2,h3,h4,h5,h6,ul,ol,dl,menu,dir,li,dt,dd,'
          + 'pre,blockquote,hr,address,figure,figcaption,form,fieldset,table,details,center';
        const isInline = (element) => {
          if (element.namespaceURI !== XHTML) { return true; }
          let display = displays.get(element);
          if (display === undefined) {
            const style = getComputedStyle(element);
            const isTakenOut = style.cssFloat !== 'none' || style.position === 'absolute' || style.position === 'fixed';
            display = isTakenOut && style.display === 'block' && lineNames.test(element.localName) ? 'inline'
              : (style.display.startsWith('inline') && element.matches(parting) ? 'block' : style.display);
            displays.set(element, display);
          }
          return display.startsWith('inline') || display === 'contents' || display.startsWith('ruby');
        };
        const numbers = new Map();
        \#(/* The elements that hold more than one paragraph and have words
           right in them: two line breaks part those (a blog's post, many a
           converted book), or a parting tag does. The body of an old web
           page is always one. */)\#
        const shared = new Set([body]);
        const partAround = (node) => node.parentElement.closest(parting);
        \#(/* The first and the last kept node of each block, and the place in
           `kept` where its paragraph of the reading text began. */)\#
        const ends = [];
        \#(/* Leave ruby notes on the printed page, but give VoiceOver only
           the base words. Ignore the same subtrees as the HTML reader
           when mapping a press or a spoken word to the page (FU146). */)\#
        body.querySelectorAll('rt,rp,rtc,noscript').forEach((node) => node.setAttribute('aria-hidden', 'true'));
        const unread = /^(\#(PublicationSemantics.unreadTags.sorted().joined(separator: "|"))|title|desc|annotation|annotation-xml)$/i;
        \#(/* The reading text leaves out what the book hides, its list of pages
           and its landmarks too (`PublicationSemantics`). A title in one of
           them would be taken for the title that is read, and shown. */)\#
        const isUnread = (element) => unread.test(element.localName) || element.hasAttribute('hidden')
          || (/^(nav|section|div|article)$/.test(element.localName)
            && /(^|\s)(page-list|landmarks|doc-pagelist|doc-landmarks)(\s|$)/.test(typesOf(element)));
        const wordy = /[\p{L}\p{N}]/u;
        const walker = document.createTreeWalker(body, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT, {
          acceptNode: (node) => node.nodeType === 1 && isUnread(node)
            ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT
        });
        \#(/* Whether a text with no word or a line break came since the last
           kept, and how many line breaks; a parting tag counts as two. */)\#
        let isParted = false;
        let breaks = 0;
        let paragraph = 0;
        const parted = [];
        for (let node = walker.nextNode(); node; node = walker.nextNode()) {
          if (node.nodeType !== 3 || !wordy.test(node.data)) {
            if (readable.has(node)) { pictures.push({element: node, words: readable.get(node), place: kept.length}); }
            if (node.nodeType === 3 || node.localName === 'br') { isParted = true; }
            if (node.nodeType === 1) { breaks += node.localName === 'br' ? 1 : (node.matches(parting) ? 2 : 0); }
            continue;
          }
          const last = kept.length - 1;
          let element = node.parentElement;
          while (element && element !== body && isInline(element)) { element = element.parentElement; }
          element = element || body;
          let number = numbers.get(element);
          \#(/* Another paragraph than the last text's, unless a heading, a
             link or the like holds both. */)\#
          const isNext = last >= 0
            && (breaks > 1 || (keptBlock[last] !== number && partAround(node) !== partAround(kept[last])))
            && !node.parentElement.closest('h1,h2,h3,h4,h5,h6,summary,pre,a[href]')?.contains(kept[last]);
          if (isNext) {
            paragraph = kept.length;
            const before = blockElements[keptBlock[last]];
            if (before.contains(element)) { shared.add(before); } else if (element.contains(before)) { shared.add(element); }
          }
          if (number === undefined || ends[number].paragraph !== paragraph) {
            if (number !== undefined) { shared.add(element); }
            number = blockElements.length;
            numbers.set(element, number);
            blockElements.push(element);
            ends.push({first: node, paragraph: paragraph});
          }
          \#(/* The paragraph goes on after an element amid its words that
             stands in no line (a note that the book hides, a line set by
             itself). The reading text runs on through that, so it is the
             paragraph's: with a block of its own there, a press on the
             words before it played from those after it. */)\#
          for (let index = last; index >= paragraph && keptBlock[index] !== number && ends[number].first !== node; index--) {
            keptBlock[index] = number;
          }
          ends[number].last = node;
          breaks = 0;
          parted.push(isParted);
          isParted = false;
          kept.push(node);
          keptBlock.push(number);
        }
        \#(/* Chinese lines up across one white space, and not across two. */)\#
        gaps = kept.map((node, index) => parted[index] && keptBlock[index - 1] === keptBlock[index]
          && !/\s$/.test(kept[index - 1].data) && !/^\s/.test(node.data) ? ' ' : '');
        \#(/* Each paragraph right in a shared element gets one of its own, to
           be pressed and gone to. With the shared one for them all, a press
           on any of them played from the first, and VoiceOver, which doesn't
           move to an element that holds the one it is on, stayed where it was.
           By its role it is to VoiceOver what a `p` is. Marks right beside
           its words in the line, as a full stop after a link, stand in it too. */)\#
        const isMarks = (node) => node && /\S/.test(node.textContent) && !wordy.test(node.textContent)
          && (node.nodeType === 3 || (node.nodeType === 1 && isInline(node)));
        blockElements.forEach((element, number) => {
          if (!shared.has(element)) { return; }
          const {first, last} = ends[number];
          let around = first.parentElement;
          while (!around.contains(last) || around.namespaceURI !== XHTML || around.closest('a[href]')) { around = around.parentElement; }
          let start = childHolding(around, first);
          let end = childHolding(around, last);
          while (isMarks(start.previousSibling)) { start = start.previousSibling; }
          while (isMarks(end.nextSibling)) { end = end.nextSibling; }
          const own = document.createElementNS(XHTML, 'span');
          own.setAttribute('role', 'paragraph');
          start.before(own);
          while (own.lastChild !== end) { own.append(own.nextSibling); }
          blockElements[number] = own;
        });
        return {
          texts: kept.map((node, index) => gaps[index] + node.data), blocks: keptBlock, links: links.length,
          pictures: pictures.map(({place}) => place), pictureWords: pictures.map(({words}) => words)
        };
      }

      function setupAligned(words, map, length, trims, edges, parts, spokenPictures = []) {
        blocks = [];
        current = -1;
        blockNumber.clear();
        \#(/* Each kept node's start in the page's text, counted as the app
           counts it: one unit between two nodes of different blocks. */)\#
        const starts = new Array(kept.length);
        let at = 0;
        for (let index = 0; index < kept.length; index++) {
          if (index > 0 && keptBlock[index] !== keptBlock[index - 1]) { at += 1; }
          at += gaps[index].length;
          starts[index] = at;
          at += kept[index].length;
        }
        if (at !== length) {
          return {ok: false, block: -1, expected: length, found: at};
        }
        const wordCount = words.length / 4;
        \#(/* One page of a chapter ends in the middle of a text as well: that
           text is cut in two there, after the page's last word, and so is
           the one the page before ends in. Both pages cut at the same place. */)\#
        const cutsStart = edges[0] >= 0 && wordCount > 0;
        const cutsEnd = edges[1] >= 0 && wordCount > 0;
        const lastEnd = wordCount ? words[words.length - 2] + words[words.length - 1] : 0;
        const lastBefore = cutsStart ? kept[cutAfter(edges[0], starts)] : null;
        const lastOnPage = cutsEnd ? cutAfter(lastEnd, starts) : null;
        const count = map.length / 3;
        const indexOfBlock = new Map();
        for (let index = 0; index < count; index++) {
          const element = blockElements[map[3 * index]];
          if (!element) {
            blocks = [];
            blockNumber.clear();
            return {ok: false, block: index, expected: -1, found: -1};
          }
          if (!element.hasAttribute('tabindex')) { element.setAttribute('tabindex', '-1'); }
          blocks.push({element: element, start: map[3 * index + 1], length: map[3 * index + 2], nodes: []});
          blockNumber.set(element, index);
          indexOfBlock.set(map[3 * index], index);
        }
        aligned = {words: words, starts: starts, length: length, cuts: cutsStart || cutsEnd};
        blocks.forEach((block, index) => listen(block.element, index));
        \#(/* A picture in no paragraph answers for the words it is read by,
           with the numbers after the paragraphs' (FU146). */)\#
        spokenPictures.forEach((number, index) => {
          const {element} = pictures[number];
          if (blockOf(element) < 0) { listen(element, blocks.length + index); }
        });

        \#(/* Which kept nodes hold a word that lined up, and each block's nodes. */)\#
        const holdsWord = new Uint8Array(kept.length);
        for (let word = 0; word < wordCount; word++) {
          \#(/* A single word can cross a span or a change of emphasis. */)\#
          const start = words[4 * word + 2];
          const end = start + words[4 * word + 3];
          for (let node = lastAtOrBefore(starts, start); node < kept.length && starts[node] < end; node++) {
            holdsWord[node] = 1;
          }
        }
        \#(/* A closing mark in its own span belongs to the final spoken word. */)\#
        if (lastOnPage !== null) { holdsWord[lastOnPage] = 1; }
        for (let index = 0; index < kept.length; index++) {
          const block = indexOfBlock.get(keptBlock[index]);
          if (block !== undefined) { blocks[block].nodes.push({node: kept[index], start: 0}); }
        }

        \#(/* The page comes into sight: first, so that what the wait hid does
           not count as hidden by the book. */)\#
        waitStyle?.remove();

        \#(/* TextMouth's rule over the book's style: an element that holds a
           word that is spoken is shown. Each element is looked at once,
           from the outermost in, since showing one changes those inside.
           The attribute's rule can lose to an important rule of the book's
           that is more specific (an id's) or set on the element itself:
           then the element's own style, made important, has the last word. */)\#
        const isHidden = (element) => {
          const computed = getComputedStyle(element);
          return computed.display === 'none' || computed.visibility !== 'visible' || computed.opacity === '0';
        };
        const seen = new Set();
        let shown = 0;
        for (let index = 0; index < kept.length; index++) {
          if (!holdsWord[index]) { continue; }
          const chain = [];
          for (let element = kept[index].parentElement; element && !seen.has(element); element = element.parentElement) {
            seen.add(element);
            chain.push(element);
          }
          for (let step = chain.length - 1; step >= 0; step--) {
            const element = chain[step];
            \#(/* Pass the inherited rule down a level. Only children on a
               spoken word's path will lose it, leaving decorations silent. */)\#
            if (element.matches('[aria-hidden="true" i]')) {
              for (const child of element.children) { child.setAttribute('aria-hidden', 'true'); }
              element.removeAttribute('aria-hidden');
            }
            \#(/* A closed `details` shows its summary alone, and of those with
               one name only one can be open. */)\#
            if (element.localName === 'details' && !element.open) {
              element.removeAttribute('name');
              element.open = true;
              shown += 1;
            }
            \#(/* What is read aloud can be selected, and so copied, also where
               the book's style forbids it (FU146). */)\#
            if (getComputedStyle(element).webkitUserSelect === 'none') {
              element.style.setProperty('-webkit-user-select', 'text', 'important');
            }
            if (!isHidden(element)) { continue; }
            element.setAttribute('data-tm-shown', '');
            shown += 1;
            if (isHidden(element)) {
              element.style.setProperty('display', 'revert', 'important');
              element.style.setProperty('visibility', 'visible', 'important');
              element.style.setProperty('opacity', '1', 'important');
            }
          }
        }

        \#(/* A document that other chapters were read from too shows only
           this chapter's part: from its first word that lined up to its
           last, and what has no words between it and the other chapters'
           (a picture between two chapters shows with both). Everything at
           or before the other chapters' last text before the part, or at
           or after their first text after it, is not shown: blocks,
           pictures, and rules alike. An element around a block of the part
           is never hidden, only what in it is the other chapters'.
           
           One page of a chapter is cut from the chapter's other pages the
           same way, at their nearest words that lined up, and inside a
           block too: a paragraph, a list, or a table that runs on over the
           page's end goes on there on the next page. What stands between
           the two pages' words (a picture, a line, the page's number, text
           that did not line up) shows on both. */)\#
        const cuts = aligned.cuts;
        if ((trims || cuts) && wordCount > 0) {
          const first = lastAtOrBefore(starts, words[2]);
          \#(/* The last word or its closing marks may end in another
             element, still on this page. */)\#
          const last = lastOnPage ?? lastAtOrBefore(starts, lastEnd - 1);
          const ownBlocks = new Set();
          const around = new Set();
          for (let index = first; index <= last; index++) {
            const block = blockElements[keptBlock[index]];
            ownBlocks.add(block);
            \#(/* A page can end inside an element set in a line, too. */)\#
            const inner = cuts ? kept[index].parentElement : block;
            for (let element = inner; element && !around.has(element); element = element.parentElement) {
              around.add(element);
            }
          }
          \#(/* The last kept node before the part, and the first after it,
             that are not the part's. */)\#
          const before = lastBefore || (trims && first > 0 ? kept[first - 1] : null);
          const after = cutsEnd ? kept[lastAtOrBefore(starts, edges[1])]
            : (trims && last + 1 < kept.length ? kept[last + 1] : null);
          \#(/* One pass over a parent's children, in order: up to and with the
             one that holds `before`, and from the one that holds `after` on,
             they are the other chapters'. (Asking each child where it stands
             against the two grew with the square of their count: 0.24 s for
             a body of 10,000 paragraphs and 1.1 s for 20,000, on a Mac.) */)\#
          const hideOthers = (parent) => {
            const beforeChild = childHolding(parent, before);
            const afterChild = childHolding(parent, after);
            let others = beforeChild !== null;
            for (let node = parent.firstChild; node; node = node.nextSibling) {
              const isOthers = others || node === afterChild;
              if (node === beforeChild) { others = false; }
              if (node === afterChild) { others = true; }
              if (cuts && isOthers && node.nodeType === Node.TEXT_NODE && /\S/.test(node.data)) {
                \#(/* A text can't be hidden itself, only an element around it. */)\#
                const cover = document.createElementNS(XHTML, 'span');
                cover.setAttribute('data-tm-outside', '');
                node.replaceWith(cover);
                cover.append(node);
                node = cover;
              }
              if (node.nodeType !== Node.ELEMENT_NODE || (!cuts && ownBlocks.has(node))) { continue; }
              if (around.has(node)) {
                hideOthers(node);
              } else if (isOthers) {
                node.setAttribute('data-tm-outside', '');
              }
            }
          };
          hideOthers(document.body || document.documentElement);
          if (cuts) { document.querySelectorAll('ol').forEach(keepNumbers); }
        }

        \#(/* Previous page and Next page, at the document's two ends. */)\#
        [parts.previous, parts.next].forEach((title, index) => {
          if (!title) { return; }
          const button = document.createElementNS(XHTML, 'button');
          button.id = partIDs[index];
          button.setAttribute('type', 'button');
          button.setAttribute('lang', parts.language);
          button.textContent = title;
          const body = document.body || document.documentElement;
          if (index === 0) { body.prepend(button); } else { body.append(button); }
        });
        hearParts();

        \#(/* The document's changes are counted from here. */)\#
        observe();
        return {ok: true, blocks: blocks.length, paints: paints, shown: shown};
      }

      \#(/* Cuts the page's text after the word that ends at `end`, with the
         marks that close it (a full stop, a quotation mark, one after a
         space that doesn't break, as in French), in two kept nodes unless a
         node ends there already; `starts` holds where each kept node
         starts. Answers the index of the node that ends at the cut. */)\#
      const closing = /(?:[\u00a0\u202f]?[^\s\p{L}\p{N}\p{Ps}])*/uy;
      function cutAfter(end, starts) {
        let index = lastAtOrBefore(starts, end - 1);
        const closed = (from) => {
          closing.lastIndex = from;
          return from + closing.exec(kept[index].data)[0].length;
        };
        let at = closed(end - starts[index]);
        \#(/* The marks can begin the block's next text: <em>word</em>. Next */)\#
        if (at === kept[index].length && keptBlock[index + 1] === keptBlock[index]) {
          index += 1;
          at = closed(0);
          if (at === 0) { return index - 1; }
        }
        const node = kept[index];
        if (at < node.length) {
          kept.splice(index + 1, 0, node.splitText(at));
          keptBlock.splice(index + 1, 0, keptBlock[index]);
          starts.splice(index + 1, 0, starts[index] + at);
        }
        return index;
      }

      \#(/* WebKit counts only the items that show, so a list cut by a page
         would begin again at 1: its first item shown is given the number it
         has in the whole list. */)\#
      function keepNumbers(list) {
        const items = Array.from(list.children).filter((element) => element.localName === 'li');
        if (!items.some(isOut)) { return; }
        const step = list.hasAttribute('reversed') ? -1 : 1;
        let number = list.hasAttribute('start') ? list.start : (step < 0 ? items.length : 1);
        for (const item of items) {
          if (item.hasAttribute('value')) { number = item.value; }
          if (!isOut(item)) {
            item.setAttribute('value', number);
            return;
          }
          number += step;
        }
      }

      \#(/* The node and the offset in it of an offset of the page's text; an
         end belongs to the node of the character before it. */)\#
      function alignedPoint(offset, isEnd) {
        const index = lastAtOrBefore(aligned.starts, isEnd ? offset - 1 : offset);
        const node = kept[index];
        return {node: node, offset: Math.min(Math.max(offset - aligned.starts[index], 0), node.length)};
      }

      \#(/* The DOM range of the chapter offsets from..<to in a book's own
         document: from the first word that lined up and ends after `from`
         to the last that starts before `to`; null when there is none. */)\#
      function alignedRange(from, to) {
        const words = aligned.words;
        const count = words.length / 4;
        if (!(to > from) || count === 0) { return null; }
        const first = firstWhere(count, i => words[4 * i] + words[4 * i + 1] > from);
        const last = firstWhere(count, i => words[4 * i] >= to, first) - 1;
        if (first >= count || last < first) { return null; }
        \#(/* An offset inside a word is the same offset in the page's word
           when the two are as long; otherwise the word's start or end. */)\#
        const inWord = (word, offset) => {
          const chapterLength = words[4 * word + 1];
          const pageLength = words[4 * word + 3];
          const local = Math.min(Math.max(offset - words[4 * word], 0), chapterLength);
          return words[4 * word + 2] + (chapterLength === pageLength ? local : (local >= chapterLength ? pageLength : 0));
        };
        const startAt = inWord(first, from);
        const endAt = inWord(last, to);
        if (!(endAt > startAt)) { return null; }
        const start = alignedPoint(startAt, false);
        const end = alignedPoint(endAt, true);
        const range = document.createRange();
        range.setStart(start.node, start.offset);
        range.setEnd(end.node, end.offset);
        return range;
      }

      function goToAnchor(name) {
        if (!aligned || blocks.length === 0) { return {found: false, block: -1}; }
        const target = anchorElement(name);
        \#(/* A link to `#`, or to `#top` where nothing has that name, goes to
           the page's beginning (the HTML standard, "scroll to the fragment"). */)\#
        if (!target && !/^(top)?$/i.test(name)) { return {found: false, block: -1}; }
        \#(/* A place in a part of the document that is not shown is no place of
           this page's; it is one of another page or another chapter, as is
           one whose first words are there: a paragraph that began on the
           page before, or an empty mark where the next chapter begins. */)\#
        const next = target
          ? kept.findIndex((node) => target.compareDocumentPosition(node) & Node.DOCUMENT_POSITION_FOLLOWING) : -1;
        if (target && (isOut(target) || (next >= 0 && isOut(kept[next].parentElement)))) {
          return {found: false, block: -1, at: next < 0 ? aligned.length : aligned.starts[next]};
        }
        let index = 0;
        if (target) {
          \#(/* The block that holds the place, or the first inside or after it;
             a picture after them all has the last one beside it. */)\#
          index = blockOf(target);
          for (let block = 0; index < 0 && block < blocks.length; block++) {
            const position = target.compareDocumentPosition(blocks[block].element);
            if (position & Node.DOCUMENT_POSITION_FOLLOWING) { index = block; }
          }
          if (index < 0) { index = blocks.length - 1; }
        }
        ownScroll = performance.now();
        if (target) { target.scrollIntoView(); } else { window.scrollTo(0, 0); }
        blocks[index].element.focus({preventScroll: true});
        return {found: true, block: index};
      }

      function focusLink(number) {
        const link = allLinks()[number];
        if (!link) { return false; }
        ownScroll = performance.now();
        \#(/* A link that has the focus already would tell VoiceOver nothing. */)\#
        if (document.activeElement === link) { link.blur(); }
        link.focus();
        return document.activeElement === link;
      }

      \#(/* The last block that starts at or before a chapter offset, by
         halving; the first block for an offset before them all. */)\#
      function blockAt(offset) {
        return Math.max(firstWhere(blocks.length, i => blocks[i].start > offset) - 1, 0);
      }

      \#(/* The node and the offset in it of a chapter offset. An offset in the
         blank lines between two blocks is the end of the block before; a
         range's end belongs to the block of the character before it. */)\#
      function point(offset, isEnd) {
        const block = blocks[blockAt(isEnd ? offset - 1 : offset)];
        const local = Math.min(Math.max(offset - block.start, 0), block.length);
        let index = block.nodes.length - 1;
        while (index > 0 && block.nodes[index].start > local) { index -= 1; }
        const entry = block.nodes[index];
        const inside = local - entry.start;
        \#(/* A highlight that touches a step of a formula covers that whole
           expression. A range ending just before it still ends before it. */)\#
        if (entry.reading != null) {
          const past = inside >= entry.reading.length || (isEnd && inside > 0);
          return {node: entry.node, offset: past ? entry.node.childNodes.length : 0};
        }
        return {node: entry.node, offset: inside};
      }

      \#(/* The DOM range of the chapter offsets from..<to, or null when empty. */)\#
      function rangeOf(from, to) {
        if (aligned) { return alignedRange(from, to); }
        if (!(to > from) || blocks.length === 0) { return null; }
        const start = point(from, false);
        const end = point(to, true);
        const range = document.createRange();
        range.setStart(start.node, start.offset);
        range.setEnd(end.node, end.offset);
        return range;
      }

      \#(/* What `reveal` keeps free, in a view `size` long, beside what it shows. */)\#
      const margin = (size) => Math.min(48, size / 4);

      \#(/* How far to scroll a view `size` long to show what stands `near` to
         `far` from its first edge, or the beginning of what is longer: just
         far enough. In the direction the lines follow each other (`isAlong`)
         the margins have to be free; across it, nothing may be cut off. */)\#
      function onward(near, far, size, isAlong) {
        const edge = isAlong ? margin(size) : 0;
        if (near >= edge && far <= size - edge) { return 0; }
        const toStart = near - margin(size);
        return near < edge ? toStart : Math.min(toStart, far - size + margin(size));
      }

      \#(/* Brings a sentence into view: first in each box around it that
         scrolls by itself (a poem's or a wide table's in a web page), from
         the innermost out, then in the window (FU146). */)\#
      function reveal(sentenceRange, wordRange) {
        let element = (wordRange || sentenceRange).startContainer.parentElement;
        for (; element && element !== document.scrollingElement; element = element.parentElement) {
          const {overflowX, overflowY} = getComputedStyle(element);
          if (!/auto|scroll/.test(overflowX + overflowY)) { continue; }
          const {left, top} = element.getBoundingClientRect();
          const {clientLeft, clientTop, clientWidth, clientHeight} = element;
          revealIn(element, left + clientLeft, top + clientTop, clientWidth, clientHeight, sentenceRange, wordRange);
        }
        revealIn(window, 0, 0, window.innerWidth, window.innerHeight, sentenceRange, wordRange);
      }

      \#(/* Scrolls `view`, `width` by `height` from `left` and `top`, just far
         enough to bring a sentence into it, when it is not. One it has no
         room for is followed word by word; where the word has no place in
         the page, any part of the sentence will do. Vertical lines, as a
         Japanese novel's, follow each other sideways, most of them from the
         right. */)\#
      function revealIn(view, left, top, width, height, sentenceRange, wordRange) {
        const {writingMode, direction} = getComputedStyle(view === window ? document.body || document.documentElement : view);
        const isVertical = writingMode !== 'horizontal-tb';
        const room = (size, isAlong) => isAlong ? size - 2 * margin(size) : size;
        const inView = (range) => {
          const box = range.getBoundingClientRect();
          return new DOMRect(box.x - left, box.y - top, box.width, box.height);
        };
        let box = inView(sentenceRange);
        if (box.width > room(width, isVertical) || box.height > room(height, !isVertical)) {
          const isPartlyShown = box.bottom > 0 && box.top < height && box.right > 0 && box.left < width;
          if (!wordRange && isPartlyShown) { return; }
          box = inView(wordRange || sentenceRange);
        }
        const down = onward(box.top, box.bottom, height, !isVertical);
        const isFromRight = isVertical ? writingMode.endsWith('-rl') : direction === 'rtl';
        const across = isFromRight
          ? -onward(width - box.right, width - box.left, width, isVertical)
          : onward(box.left, box.right, width, isVertical);
        \#(/* A step that the view's end stopped is not tried again at every
           word: it would pass for a scroll, and hide the person's own. */)\#
        const before = scrollPosition(view);
        const step = [before, across, down].join();
        if ((Math.abs(across) < 1 && Math.abs(down) < 1) || step === lastSteps.get(view)?.step) { return; }
        \#(/* At once: the next view is measured with the words in their new place. */)\#
        view.scrollBy({left: across, top: down, behavior: 'instant'});
        const after = scrollPosition(view);
        lastSteps.set(view, {step, after: after === before ? lastSteps.get(view)?.after : after});
      }

      function show(s0, s1, w0, w1, scroll, mark, paintsWord = true) {
        if (blocks.length === 0) { return -1; }
        const sentenceRange = rangeOf(s0, s1);
        const wordRange = rangeOf(w0, w1);
        if (paints) {
          sentence.clear();
          word.clear();
          if (sentenceRange) { sentence.add(sentenceRange); }
          if (wordRange && paintsWord) { word.add(wordRange); }
        }
        \#(/* The sentence's block is marked only when the app asks (`mark`,
           while the book rests), and the attribute changes only when the
           block marked does: each change has the iPhone's VoiceOver say
           "Current location". In a book's own document a sentence none of
           whose words lined up paints nothing, and its block is still the
           one marked. */)\#
        const next = mark && (sentenceRange || (aligned && s1 > s0)) ? blockAt(s0) : -1;
        if (next !== current) {
          if (current >= 0) { blocks[current].element.removeAttribute('aria-current'); }
          if (next >= 0) { blocks[next].element.setAttribute('aria-current', 'location'); }
          current = next;
        }
        if (scroll && sentenceRange) { reveal(sentenceRange, wordRange); }
        return current;
      }

      function focusBlock(index, anew) {
        const block = blocks[index];
        if (!block) { return false; }
        ownScroll = performance.now();
        if (anew && document.activeElement === block.element) { block.element.blur(); }
        block.element.focus();
        return document.activeElement === block.element;
      }

      \#(/* What stays an item, a line, or a voice of its own to VoiceOver. */)\#
      const apart = 'a,br,button,input,select,textarea,img,svg,math,audio,video,canvas,object,iframe,details,table,'
        + 'ul,ol,dl,[role],[lang],[tabindex],[aria-label],[aria-labelledby],[aria-hidden]';
      \#(/* The paragraphs this script gave their role, with the one each had:
         `paragraph` where `prepare` made the element, or none. */)\#
      const telling = new Map();
      function tellOfSwipes(tells) {
        telling.forEach((role, element) => {
          if (role) { element.setAttribute('role', role); } else { element.removeAttribute('role'); }
        });
        telling.clear();
        for (const {element} of tells ? blocks : []) {
          const role = element.getAttribute('role');
          const isParagraph = role === 'paragraph' || (role === null && element.localName === 'p');
          if (!isParagraph || element.querySelector(apart)) { continue; }
          element.setAttribute('role', 'text');
          telling.set(element, role);
        }
        return telling.size;
      }

      \#(/* Only page breaks with two names change. Their visible numbers
         are outside the reading text, so every mapped word stays put. */)\#
      function namePages(usePrint) {
        for (const page of document.querySelectorAll('[role="doc-pagebreak"][data-print]')) {
          const names = page.dataset;
          page.setAttribute('aria-label', usePrint ? names.printName : names.brailleName);
          page.firstElementChild.textContent = usePrint ? names.print : names.braille;
        }
      }

      function state(full) {
        const texts = (highlight) => highlight ? Array.from(highlight, (range) => range.toString()) : [];
        const result = {
          blocks: blocks.length,
          current: current,
          paints: paints,
          sentence: texts(sentence),
          word: texts(word),
          currentBlocks: Array.from(document.querySelectorAll('[aria-current]'), (element) => element.id),
          live: document.querySelectorAll(
            '[aria-live],[role=alert],[role=status],[role=log],[role=timer],[role=marquee]').length,
          currentChanges: currentChanges,
          otherChanges: otherChanges,
          active: document.activeElement ? document.activeElement.id : '',
          scrollY: window.scrollY
        };
        if (full) {
          result.tags = blocks.map((block) => block.element.tagName.toLowerCase());
          result.texts = blocks.map((block) => block.nodes.map((entry) => entry.reading ?? entry.node.data).join(''));
          result.starts = blocks.map((block) => block.start);
        }
        return result;
      }

      \#(/* The number of the block that holds a node of the page, or -1. */)\#
      function blockOf(node) {
        if (aligned) {
          for (let element = node instanceof Element ? node : null; element; element = element.parentElement) {
            const index = blockNumber.get(element);
            if (index !== undefined) { return index; }
          }
          return -1;
        }
        const element = node instanceof Element ? node.closest('[tabindex][id^="b"]') : null;
        const index = element ? Number(element.id.slice(1)) : -1;
        return Number.isInteger(index) && blocks[index] && blocks[index].element === element ? index : -1;
      }

      \#(/* The page's links in order, by which a link has its number. */)\#
      function allLinks() {
        return Array.from(document.querySelectorAll('a[href]'));
      }

      \#(/* The link that holds a node of the page, or null. */)\#
      function linkOf(node) {
        return node instanceof Element ? node.closest('a[href]') : null;
      }

      \#(/* A native fraction has no slash in its text nodes. For a selection
         containing a complete formula, use the generated page's text map.
         Its nodes already leave out page numbers and silent note marks.
         A publisher's page needs the source check below instead. */)\#
      function selectedReading(selection) {
        if (aligned || selection?.rangeCount !== 1 || selection.isCollapsed || !document.querySelector('math')) {
          return null;
        }
        const range = selection.getRangeAt(0);
        let usedMath = false;
        const pieces = [];
        let previous = null;
        for (const block of blocks) {
          if (!range.intersectsNode(block.element)) { continue; }
          let words = '';
          for (const {node, reading} of block.nodes) {
            if (!range.intersectsNode(node)) { continue; }
            \#(/* Only the two endpoints can cut a node. A fresh range
               leaves the selection, its direction and focus untouched. */)\#
            const begins = node.contains(range.startContainer);
            const ends = node.contains(range.endContainer);
            if (begins || ends) {
              const part = document.createRange();
              part.selectNodeContents(node);
              if (begins) { part.setStart(range.startContainer, range.startOffset); }
              if (ends) { part.setEnd(range.endContainer, range.endOffset); }
              const selected = part.toString();
              if (reading == null || selected !== node.textContent) { words += selected; continue; }
            }
            if (reading != null) { usedMath = true; }
            words += reading ?? node.data;
          }
          if (!words) { continue; }
          if (previous) {
            const row = block.element.closest('tr');
            pieces.push(row && row === previous.closest('tr') ? '\t' : '\n\n');
          }
          pieces.push(words);
          previous = block.element;
        }
        return usedMath ? pieces.join('') : null;
      }

      \#(/* Where the letters of `text` end in `words`, read from `start` on,
         or -1 where other letters stand. The two differ in white space:
         WebKit's words join a source's lines, and have the parts of a
         formula on lines of their own. An operator nobody sees is no letter. */)\#
      function endOfLetters(text, words, start) {
        const isSilent = (code) => code <= 32 || code === 160 || (code >= 0x2061 && code <= 0x2064);
        let end = start;
        for (let index = 0, at = start; start >= 0 && index < text.length; index++) {
          const code = text.charCodeAt(index);
          if (isSilent(code)) { continue; }
          while (isSilent(words.charCodeAt(at))) { at += 1; }
          if (words.charCodeAt(at) !== code) { return -1; }
          end = at += 1;
        }
        return end;
      }

      \#(/* A publisher's math has no entry in the generated page's map.
         Hand the reader just the complete formulas, interleaved with
         the selected prose. Never substitute hidden or unselected text
         when WebKit's visible selection and the nodes disagree. */)\#
      function publisherSelection(selection, words) {
        if (!words || selection.rangeCount !== 1 || !document.querySelector('math')) { return words; }
        const rest = selection.getRangeAt(0).cloneRange();
        const pieces = [];
        const serializer = new XMLSerializer();
        let checked = 0;
        let last = null;
        \#(/* Of WebKit's white space beside a formula only an empty line says
           something. Whether a space stands there, the page's nodes tell. */)\#
        const beside = (gap, isSpaced) => !gap ? '' : gap.includes('\n\n') ? '\n\n' : isSpaced ? ' ' : '';
        \#(/* The prose after the last formula, which is `source` in the nodes. */)\#
        const prose = (source, end) => {
          const found = words.slice(checked, end);
          const bare = last ? found.trimStart() : found;
          return beside(found.slice(0, found.length - bare.length), /^\s/.test(source) || !last?.nextSibling) + bare;
        };
        for (const math of document.querySelectorAll('math')) {
          if (!rest.intersectsNode(math)) { continue; }
          \#(/* Bound separate XML parses even on a page of tiny formulas.
             The book's page already has a two megabyte limit. */)\#
          if (pieces.length >= 3 * 128) { return words; }
          \#(/* A formula cut by the selection is left to WebKit's own words. */)\#
          if (rest.comparePoint(math, 0) !== 0 || rest.comparePoint(math, math.childNodes.length) !== 0) { return words; }
          const before = rest.cloneRange();
          before.setEndBefore(math);
          const source = before.toString();
          \#(/* Its source in TeX, which many publishers add, is never shown. */)\#
          const seen = math.cloneNode(true);
          seen.querySelectorAll('annotation,annotation-xml').forEach((note) => note.remove());
          const start = endOfLetters(source, words, checked);
          const end = endOfLetters(seen.textContent, words, start);
          if (end <= start) { return words; }
          const literal = words.slice(start, end).trimStart();
          const gap = words.slice(start, end - literal.length);
          pieces.push(prose(source, start) + beside(gap, /\s$/.test(source) || !math.previousSibling),
            serializer.serializeToString(math), literal);
          checked = end;
          last = math;
          rest.setStartAfter(math);
        }
        const source = rest.toString();
        const end = endOfLetters(source, words, checked);
        if (!last || end < 0 || words.slice(end).trim()) { return words; }
        pieces.push(prose(source, words.length));
        return pieces;
      }

      \#(/* The words selected in the page, without page labels, buttons
         and the silent numbers of Markdown notes. They stay out
         only while this runs: kept out of every selection by a style sheet,
         they would be another page to VoiceOver and to Copy. */)\#
      function selectedWords() {
        const reading = selectedReading(getSelection());
        if (reading != null) { return reading; }
        const marks = document.querySelectorAll('[role~="doc-pagebreak"],[*|type~="pagebreak"],button'
          + (aligned ? '' : ',a[data-tm-note]'));
        \#(/* A publisher may already have set user-select, or have a rule
           that depends on whether the element has a style attribute. */)\#
        const styles = Array.from(marks, (mark) => mark.getAttribute('style'));
        try {
          marks.forEach((mark) => mark.style?.setProperty('-webkit-user-select', 'none', 'important'));
          const selection = getSelection();
          const words = selection?.toString() || '';
          return aligned ? publisherSelection(selection, words) : words;
        } finally {
          marks.forEach((mark, index) => {
            \#(/* Written first even where there was none: WebKit leaves an
               empty attribute in place of one that only a script's
               setProperty made. */)\#
            mark.setAttribute('style', styles[index] ?? '');
            if (styles[index] === null) { mark.removeAttribute('style'); }
          });
        }
      }

      document.addEventListener('focusin', (event) => {
        const block = blockOf(event.target);
        post('focus', block);
        if (linkOf(event.target)) { post('linkfocus', block); }
      });
      \#(/* A pressed link tells its number before the navigation it asks for,
         so Go Back, or Cancel in a web link's question, can return to it. */)\#
      document.addEventListener('click', (event) => {
        const link = linkOf(event.target);
        if (!link) { return; }
        post('link', allLinks().indexOf(link));
        \#(/* The generated page already knows where this numbered note is.
           The publisher's own page uses the usual book navigation instead. */)\#
        if (!aligned && link.hasAttribute('data-tm-note')) {
          event.preventDefault();
          post('note', Number(link.getAttribute('data-tm-note')));
        }
      }, true);
      \#(/* A link's own menu is never shown: pressing the link asks first. */)\#
      document.addEventListener('contextmenu', (event) => {
        if (linkOf(event.target)) { event.preventDefault(); }
      });
      window.addEventListener('blur', () => post('blur', -1));
      \#(/* The page has the keyboard, and from here on WebKit answers for it
         when VoiceOver asks where the focus is (B290). The message carries
         the page's clock, which no message's way to the app delays. */)\#
      window.addEventListener('focus', () => post('live', Date.now()));
      \#(/* `capture`: a box's own scroll reaches no other listener here. */)\#
      window.addEventListener('scroll', (event) => {
        const view = event.target === document ? window : event.target;
        const last = lastSteps.get(view);
        lastSteps.delete(view);
        if (last && last.after === scrollPosition(view)) { return; }
        const now = performance.now();
        \#(/* Focus and links can move several boxes at once. */)\#
        if (now - ownScroll < 300 || now - lastScrollPost < 1000) { return; }
        lastScrollPost = now;
        post('scroll', -1);
      }, {passive: true, capture: true});

      window.textmouth = {
        setup: setup, show: show, focusBlock: focusBlock, tellOfSwipes: tellOfSwipes, namePages: namePages, state: state,
        prepare: prepare, setupAligned: setupAligned, goToAnchor: goToAnchor, focusLink: focusLink,
        selectedWords: selectedWords
      };
    })();
    """# // l10n: no (a script)
}

private extension DefaultStringInterpolation {
    /// What a comment of the scripts adds to them: nothing.
    mutating func appendInterpolation() {}
}
