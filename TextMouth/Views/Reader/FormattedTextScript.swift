import Foundation

/// The style sheet and the script of the formatted Book content (FR78), as
/// Swift strings: the iPhone app has no `Resources/` folder, and both apps
/// load the same page.
///
/// The script is TextMouth's own. It runs in a content world of its own
/// (`FormattedTextLockdown.world`), where the page's scripts, which never
/// run at all, could not reach it, and it is the only thing in the page that
/// talks to the app.
enum FormattedTextScript {
    /// The name of the script's message handler, and of the object the
    /// script's functions hang on in its world.
    static let name = "textmouth" // l10n: no (an identifier in the script)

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
    ///   stands closer to its neighbors than one of the body.
    /// - A web link (phase 4) has no touch-and-hold menu on the iPhone
    ///   (`-webkit-touch-callout`), as the script gives it no right-click
    ///   menu on the Mac: pressing it, which asks first, is its one way out.
    static let styleSheet = """
    :root{color-scheme:light dark}\
    html{-webkit-text-size-adjust:100%;touch-action:manipulation}\
    body{margin:0;padding:16px;font:-apple-system-body;line-height:1.5;overflow-wrap:break-word}\
    p,h1,h2,h3,h4,h5,h6,figcaption,pre,th,td{white-space:pre-wrap;margin:0 0 1em}\
    h1,h2,h3,h4,h5,h6{line-height:1.25}\
    figure{margin:0 0 1em;padding-inline-start:.75em;border-inline-start:3px solid GrayText}\
    figcaption{margin:0}\
    ul,ol{margin:0 0 1em;padding-inline-start:1.75em}\
    li>p,li>pre,li>ul,li>ol{margin-bottom:.35em}\
    blockquote{margin:0 0 1em 0;margin-inline-start:.75em;padding-inline-start:.75em;border-inline-start:2px solid GrayText}\
    blockquote>:last-child{margin-bottom:0}\
    code,pre{font-family:ui-monospace,monospace;font-size:.9em}\
    pre code{font-size:1em}\
    table{border-collapse:collapse;margin:0 0 1em}\
    th,td{border:1px solid GrayText;padding:.25em .5em;text-align:start;vertical-align:top}\
    a{-webkit-touch-callout:none}\
    [tabindex]:focus{outline:2px solid Highlight;outline-offset:2px}\
    [role=doc-pagebreak]{display:inline-block;margin:0 .4em;padding:0 .4em;border:1px solid GrayText;\
    border-radius:4px;font:-apple-system-footnote;color:GrayText;white-space:nowrap}\
    body>[role=doc-pagebreak]{display:block;width:max-content;margin:0 auto 1em}\
    button{display:block;margin:0 auto 1em;padding:.4em 1em;font:inherit}\
    ::highlight(tm-sentence){background-color:rgba(255,204,0,.28)}\
    ::highlight(tm-word){background-color:rgba(255,149,0,.55);text-decoration:underline;text-decoration-thickness:.15em}\
    @media (prefers-color-scheme:dark){\
    ::highlight(tm-sentence){background-color:rgba(255,214,10,.24)}\
    ::highlight(tm-word){background-color:rgba(255,159,10,.5)}}\
    @media (prefers-contrast:more){\
    ::highlight(tm-sentence){background-color:rgba(255,204,0,.5)}\
    ::highlight(tm-word){background-color:rgba(255,149,0,.85);text-decoration-thickness:.2em}}
    """ // l10n: no (a style sheet)

    /// The id of the Previous part button, which stands before the blocks
    /// of a window that does not begin its chapter.
    static let previousPartID = "tm-previous-part" // l10n: no (an element id)

    /// The id of the Next part button, which stands after the blocks of a
    /// window that does not end its chapter.
    static let nextPartID = "tm-next-part" // l10n: no (an element id)

    /// The script. The app calls five functions of `textmouth` in the
    /// script's world, and the script posts seven kinds of message.
    ///
    /// Functions:
    /// - `setup(map)`: pairs the writer's map (each block's start and length
    ///   in the chapter's reading text, flat) with the page's blocks, and
    ///   checks every length. It answers `{ok: true, blocks, paints}`, or
    ///   `{ok: false, block, expected, found}` at the first block whose text
    ///   is not as long as the map says, which is a bug of the writer's.
    /// - `show(s0, s1, w0, w1, scroll, mark)`: paints the sentence `s0..<s1`
    ///   and the word `w0..<w1` (chapter offsets; an empty range paints
    ///   nothing), puts `aria-current="location"` on the sentence's block
    ///   when `mark` is true and on no block when it is false, and, when
    ///   `scroll` is true, brings the sentence into view if it is not. The
    ///   app marks the block only while the book rests (B58), since the
    ///   iPhone's VoiceOver says "Current location" at each change of the
    ///   mark. It answers the number of the block marked, or -1. Setting and
    ///   removing `aria-current`, only when the block marked changes, are
    ///   the only changes it makes to the document.
    /// - `focusBlock(n)`: gives block `n` keyboard focus, which VoiceOver's
    ///   cursor follows. It answers whether the block took it.
    /// - `blockAtPoint(x, y)`: the number of the block at a point of the
    ///   view, or -1: how the iPhone, whose VoiceOver moves no keyboard
    ///   focus, learns which block VoiceOver is on.
    /// - `state(full)`: what the page holds, for tests and diagnosis: the
    ///   highlights' text, the blocks with `aria-current`, the live regions
    ///   (always none), and the count of document changes other than
    ///   `aria-current`'s; with `full`, each block's tag and text too.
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
    /// - `scroll`: the person scrolled the page (not this script), at most
    ///   once a second.
    /// - `part`: Previous part (`block` -1) or Next part (`block` 1) was
    ///   pressed, by a click of any kind: the buttons are buttons, so
    ///   VoiceOver's press, a click, and a tap all press them.
    ///
    /// A right click (or Control-click) on a link shows no menu: the script
    /// cancels the link's `contextmenu`, so no menu offers to open or
    /// download the link without the question, which pressing it asks.
    ///
    /// A text block's words may be several text nodes: a page break parts
    /// them, and WebKit's parser splits a long run of text. The script takes
    /// a block's text to be its text nodes in order, without any inside an
    /// element hidden from assistive technology (a page break's number).
    static let source = #"""
    (function () {
      'use strict';
      const handler = window.webkit.messageHandlers.textmouth;
      const post = (type, block) => handler.postMessage({type: type, block: block});

      // Each block: its element, where its text starts in the chapter, its
      // length, and its text nodes with each one's start inside the block.
      let blocks = [];
      // The block that has aria-current, or -1.
      let current = -1;
      // When this script last scrolled the page or moved focus, and when it
      // last reported a scroll of the person's.
      let ownScroll = -1000;
      let lastScrollPost = -1000;
      // Document changes seen: aria-current's, and all others.
      let currentChanges = 0;
      let otherChanges = 0;

      // The CSS Custom Highlight API (Safari 17.2); without it nothing is
      // painted, and aria-current is still set as the app asks.
      const paints = typeof Highlight === 'function' && typeof CSS !== 'undefined' && !!CSS.highlights;
      const sentence = paints ? new Highlight() : null;
      const word = paints ? new Highlight() : null;
      if (paints) {
        word.priority = 1;
        CSS.highlights.set('tm-sentence', sentence);
        CSS.highlights.set('tm-word', word);
      }

      // A block's text nodes, in order, without those hidden from assistive
      // technology, and their total length.
      function textOf(element) {
        const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT, {
          acceptNode: (node) => node.parentElement.closest('[aria-hidden="true"]')
            ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT
        });
        const nodes = [];
        let length = 0;
        for (let node = walker.nextNode(); node; node = walker.nextNode()) {
          nodes.push({node: node, start: length});
          length += node.length;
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
          // A listener of its own gives the block accessibility's press.
          element.addEventListener('click', (event) => {
            // A click on a link presses the link, and plays nothing.
            if (linkOf(event.target)) { return; }
            if (event.detail === 0 || event.detail === 2) {
              post('activate', index);
            } else if (event.detail === 1) {
              post('click', index);
            }
          });
        }
        if (document.getElementById('b' + count)) {
          // The page holds a block the map does not.
          blocks = [];
          return {ok: false, block: count, expected: -1, found: 0};
        }
        // Previous part and Next part, where the window has them (the ids
        // are `previousPartID` and `nextPartID`).
        [['tm-previous-part', -1], ['tm-next-part', 1]].forEach(([id, direction]) => {
          const button = document.getElementById(id);
          if (button) { button.addEventListener('click', () => post('part', direction)); }
        });
        new MutationObserver((records) => {
          for (const record of records) {
            if (record.type === 'attributes' && record.attributeName === 'aria-current') {
              currentChanges += 1;
            } else {
              otherChanges += 1;
            }
          }
        }).observe(document.documentElement, {attributes: true, childList: true, characterData: true, subtree: true});
        return {ok: true, blocks: blocks.length, paints: paints};
      }

      // The last block that starts at or before a chapter offset, by
      // halving; the first block for an offset before them all.
      function blockAt(offset) {
        let low = 0;
        let high = blocks.length;
        while (low < high) {
          const middle = (low + high) >> 1;
          if (blocks[middle].start <= offset) { low = middle + 1; } else { high = middle; }
        }
        return Math.max(low - 1, 0);
      }

      // The node and the offset in it of a chapter offset. An offset in the
      // blank lines between two blocks is the end of the block before; a
      // range's end belongs to the block of the character before it.
      function point(offset, isEnd) {
        const block = blocks[blockAt(isEnd ? offset - 1 : offset)];
        const local = Math.min(Math.max(offset - block.start, 0), block.length);
        let index = block.nodes.length - 1;
        while (index > 0 && block.nodes[index].start > local) { index -= 1; }
        return {node: block.nodes[index].node, offset: local - block.nodes[index].start};
      }

      // The DOM range of the chapter offsets from..<to, or null when empty.
      function rangeOf(from, to) {
        if (!(to > from) || blocks.length === 0) { return null; }
        const start = point(from, false);
        const end = point(to, true);
        const range = document.createRange();
        range.setStart(start.node, start.offset);
        range.setEnd(end.node, end.offset);
        return range;
      }

      // Scrolls just far enough to bring a range into view, when it is not.
      function reveal(range) {
        const box = range.getBoundingClientRect();
        const height = window.innerHeight;
        const margin = Math.min(48, height / 4);
        let by = 0;
        if (box.top < margin) {
          by = box.top - margin;
        } else if (box.bottom > height - margin) {
          by = Math.min(box.top - margin, box.bottom - height + margin);
        }
        if (Math.abs(by) >= 1) {
          ownScroll = performance.now();
          window.scrollBy(0, by);
        }
      }

      function show(s0, s1, w0, w1, scroll, mark) {
        if (blocks.length === 0) { return -1; }
        const sentenceRange = rangeOf(s0, s1);
        const wordRange = rangeOf(w0, w1);
        if (paints) {
          sentence.clear();
          word.clear();
          if (sentenceRange) { sentence.add(sentenceRange); }
          if (wordRange) { word.add(wordRange); }
        }
        // The sentence's block is marked only when the app asks (`mark`,
        // while the book rests), and the attribute changes only when the
        // block marked does: each change has the iPhone's VoiceOver say
        // "Current location".
        const next = mark && sentenceRange ? blockAt(s0) : -1;
        if (next !== current) {
          if (current >= 0) { blocks[current].element.removeAttribute('aria-current'); }
          if (next >= 0) { blocks[next].element.setAttribute('aria-current', 'location'); }
          current = next;
        }
        if (scroll && sentenceRange) { reveal(sentenceRange); }
        return current;
      }

      function focusBlock(index) {
        const block = blocks[index];
        if (!block) { return false; }
        ownScroll = performance.now();
        block.element.focus();
        return document.activeElement === block.element;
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
          result.texts = blocks.map((block) => block.nodes.map((entry) => entry.node.data).join(''));
          result.starts = blocks.map((block) => block.start);
        }
        return result;
      }

      // The number of the block that holds a node of the page, or -1.
      function blockOf(node) {
        const element = node instanceof Element ? node.closest('[tabindex][id^="b"]') : null;
        const index = element ? Number(element.id.slice(1)) : -1;
        return Number.isInteger(index) && blocks[index] && blocks[index].element === element ? index : -1;
      }

      function blockAtPoint(x, y) {
        return blockOf(document.elementFromPoint(x, y));
      }

      // The link that holds a node of the page, or null.
      function linkOf(node) {
        return node instanceof Element ? node.closest('a[href]') : null;
      }

      document.addEventListener('focusin', (event) => {
        const block = blockOf(event.target);
        post('focus', block);
        if (linkOf(event.target)) { post('linkfocus', block); }
      });
      // A link's own menu is never shown: pressing the link asks first.
      document.addEventListener('contextmenu', (event) => {
        if (linkOf(event.target)) { event.preventDefault(); }
      });
      window.addEventListener('blur', () => post('blur', -1));
      window.addEventListener('scroll', () => {
        const now = performance.now();
        // A scroll just after this script's own is its own.
        if (now - ownScroll < 300 || now - lastScrollPost < 1000) { return; }
        lastScrollPost = now;
        post('scroll', -1);
      }, {passive: true});

      window.textmouth = {setup: setup, show: show, focusBlock: focusBlock, blockAtPoint: blockAtPoint, state: state};
    })();
    """# // l10n: no (a script)
}
