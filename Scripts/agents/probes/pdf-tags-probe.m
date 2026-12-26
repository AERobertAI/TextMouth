// Probe of a PDF's tags (FMT49): what Core Graphics' own tagging writes, and what Apple's PDF engine makes of a file's
// tags. PDFKit, and so Preview and Safari, draws a PDF with that engine and builds VoiceOver's elements from its answers.
//
//     xcrun clang -fobjc-arc -framework Foundation -framework CoreGraphics -framework CoreText \
//         Scripts/agents/probes/pdf-tags-probe.m -o "$TMPDIR/pdf-tags-probe"
//     "$TMPDIR/pdf-tags-probe" draw "$TMPDIR"          # old-calls.pdf and, from macOS 27, new-calls.pdf
//     "$TMPDIR/pdf-tags-probe" read FILE.pdf           # any PDF, an export of TextMouth's too
//
// `draw` draws the same three pages with each family of calls: CGPDFContextBeginTag (macOS 10.15, iOS 13), and
// CGPDFStructureElement (macOS 27, iOS 27). `read` prints the engine's elements, page by page, with their words.
//
// It has no window and no sound, and touches no system service. `read` calls functions of Core Graphics that are in no
// header, so their signatures here are guesses from their names: for this probe, never for the app. A wrong guess ends
// the program with a line, not with a crash report.
//
// The results of December 26, 2026 are at the end of this file.

#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#import <Foundation/Foundation.h>
#include <signal.h>
#include <unistd.h>

// MARK: - Reading What the Engine Makes of the Tags

typedef const void *TaggedNode;
extern TaggedNode CGPDFPageCopyRootTaggedNode(CGPDFPageRef page);
extern bool CGPDFTaggedNodeIsFromTaggedStructure(TaggedNode node);
extern CGPDFTagType CGPDFTaggedNodeGetType(TaggedNode node);
extern size_t CGPDFTaggedNodeGetChildCount(TaggedNode node);
extern TaggedNode CGPDFTaggedNodeGetChildAtIndex(TaggedNode node, size_t index);
extern CFStringRef CGPDFTaggedNodeCreateString(TaggedNode node);
extern CFStringRef CGPDFTaggedNodeGetAltText(TaggedNode node);

/// Ends the program without a crash report: a call was not as guessed.
static void leave(int number) {
    static const char message[] = "a call was not as guessed\n";
    write(STDERR_FILENO, message, sizeof message - 1);
    _exit(3);
}

/// Prints `node`, `depth` deep, and the elements under it. The engine's node for each word has no type, and is left out.
static void show(TaggedNode node, int depth) {
    const char *name = node ? CGPDFTagTypeGetName(CGPDFTaggedNodeGetType(node)) : NULL;
    if (name == NULL) return;
    NSString *words = CFBridgingRelease(CGPDFTaggedNodeCreateString(node));
    NSString *description = (__bridge NSString *)CGPDFTaggedNodeGetAltText(node);
    printf("%*s%s", depth * 2, "", name);
    if (description) printf(" described \"%s\"", description.UTF8String);
    if (depth > 0) printf(" \"%s\"", [words stringByReplacingOccurrencesOfString:@"\n" withString:@" | "].UTF8String ?: "");
    printf("\n");
    for (size_t index = 0; index < CGPDFTaggedNodeGetChildCount(node); index++) {
        show(CGPDFTaggedNodeGetChildAtIndex(node, index), depth + 1);
    }
}

/// Prints what the engine makes of each page of the file at `path`.
static int readFile(NSString *path) {
    for (int number = 1; number < NSIG; number++) {
        if (number == SIGSEGV || number == SIGBUS || number == SIGILL || number == SIGTRAP || number == SIGABRT) signal(number, leave);
    }
    CGPDFDocumentRef file = CGPDFDocumentCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path]);
    if (file == NULL) return 1;
    for (size_t number = 1; number <= CGPDFDocumentGetNumberOfPages(file); number++) {
        TaggedNode root = CGPDFPageCopyRootTaggedNode(CGPDFDocumentGetPage(file, number));
        BOOL usesTags = root && CGPDFTaggedNodeIsFromTaggedStructure(root);
        printf("page %zu, %s\n", number, usesTags ? "from its tags" : "guessed from its layout: no tag of this page was used");
        show(root, 0);
        if (root) CFRelease(root);
    }
    CGPDFDocumentRelease(file);
    return 0;
}

// MARK: - Drawing With Core Graphics' Own Tags

/// The file being drawn, whether with the calls of macOS 27, and with those the element that is open.
static CGContextRef context;
static BOOL usesNewCalls;
static id openElement;

/// Draws `text` with its baseline at (x, y), a line's runs in the order they are read when `inReadingOrder`, and answers its width.
static CGFloat drawText(NSString *text, CGFloat x, CGFloat y, BOOL inReadingOrder) {
    id font = CFBridgingRelease(CTFontCreateWithName(CFSTR("Helvetica"), 12, NULL));
    NSAttributedString *string = [[NSAttributedString alloc] initWithString:text attributes:@{(id)kCTFontAttributeName: font}];
    id line = CFBridgingRelease(CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)string));
    NSArray *runs = (__bridge NSArray *)CTLineGetGlyphRuns((__bridge CTLineRef)line);
    if (inReadingOrder) {
        runs = [runs sortedArrayUsingComparator:^NSComparisonResult(id first, id second) {
            return CTRunGetStringRange((__bridge CTRunRef)first).location < CTRunGetStringRange((__bridge CTRunRef)second).location ? -1 : 1;
        }];
    }
    for (id run in runs) {
        CGContextSetTextPosition(context, x, y);
        CTRunDraw((__bridge CTRunRef)run, context, CFRangeMake(0, 0));
    }
    return CTLineGetTypographicBounds((__bridge CTLineRef)line, NULL, NULL, NULL);
}

/// Draws what `drawing` draws as content of the element that is open.
static void content(CGPDFTagType type, void (^drawing)(void)) {
    if (@available(macOS 27.0, *)) {
        if (usesNewCalls) {
            id item = CFBridgingRelease(CGPDFContextBeginMarkedContentSequence(context, type));
            drawing();
            CGPDFContextEndMarkedContentSequence(context);
            CGPDFStructureElementAddMarkedContentItem((__bridge CGPDFStructureElementRef)openElement, (__bridge CGPDFMarkedContentItemRef)item);
            return;
        }
    }
    drawing();
}

/// Draws an element of `type`, described by `description` if at all, that holds what `kids` draws.
static void element(CGPDFTagType type, NSString *description, void (^kids)(void)) {
    if (@available(macOS 27.0, *)) {
        if (usesNewCalls) {
            id parent = openElement;
            openElement = CFBridgingRelease(CGPDFStructureElementCreate(type));
            CGPDFStructureElementRef made = (__bridge CGPDFStructureElementRef)openElement;
            if (description) CGPDFStructureElementSetAlternativeText(made, (__bridge CFStringRef)description);
            kids();
            if (parent) CGPDFStructureElementAddStructureElement((__bridge CGPDFStructureElementRef)parent, made);
            if (!parent) CGPDFContextAddStructureTreeRootChild(context, made);
            openElement = parent;
            return;
        }
    }
    // The older calls make the document's element themselves.
    if (type == CGPDFTagTypeDocument) return kids();
    CGPDFContextBeginTag(context, type, description ? (__bridge CFDictionaryRef)@{(id)kCGPDFTagPropertyAlternativeText: description} : NULL);
    kids();
    CGPDFContextEndTag(context);
}

/// Draws an element of `type` that holds the words `text`.
static void words(CGPDFTagType type, NSString *text, CGFloat x, CGFloat y) {
    element(type, nil, ^{ content(type, ^{ drawText(text, x, y, NO); }); });
}

/// Draws a row of a table at `y`, its cells of `type`.
static void row(CGPDFTagType type, NSString *first, NSString *second, CGFloat y) {
    element(CGPDFTagTypeTableRow, nil, ^{ words(type, first, 72, y); words(type, second, 200, y); });
}

/// Ends the page and begins the next.
static void nextPage(void) {
    CGPDFContextEndPage(context);
    CGPDFContextBeginPage(context, NULL);
}

/// Draws the three pages: a link, a picture, Hebrew, and a paragraph and a table that go on over a page's end.
static void drawPages(void) {
    element(CGPDFTagTypeParagraph, nil, ^{
        __block CGFloat x = 72;
        content(CGPDFTagTypeParagraph, ^{ x += drawText(@"See ", x, 700, NO); });
        element(CGPDFTagTypeLink, nil, ^{
            __block CGFloat width = 0;
            content(CGPDFTagTypeLink, ^{ width = drawText(@"the knot index", x, 700, NO); });
            id reference = nil;
            if (@available(macOS 27.0, *)) {
                if (usesNewCalls) reference = CFBridgingRelease(CGPDFContextBeginObjectReference(context));
            }
            CGPDFContextSetURLForRect(context, (__bridge CFURLRef)[NSURL URLWithString:@"https://example.org/"], CGRectMake(x, 696, width, 14));
            if (@available(macOS 27.0, *)) {
                if (usesNewCalls) {
                    CGPDFContextEndObjectReference(context);
                    CGPDFStructureElementAddMarkedContentItem(
                        (__bridge CGPDFStructureElementRef)openElement, (__bridge CGPDFMarkedContentItemRef)reference);
                }
            }
            x += width;
        });
        content(CGPDFTagTypeParagraph, ^{ drawText(@" for more.", x, 700, NO); });
    });
    element(CGPDFTagTypeFigure, @"A coil of rope", ^{
        content(CGPDFTagTypeFigure, ^{ CGContextFillRect(context, CGRectMake(72, 640, 40, 30)); });
    });
    // Three words of Hebrew: a line drawn as it is seen, and one drawn word by word as it is read.
    NSString *hebrew = @"\u05E9\u05DC\u05D5\u05DD \u05E2\u05D5\u05DC\u05DD \u05D8\u05D5\u05D1";
    element(CGPDFTagTypeParagraph, nil, ^{ content(CGPDFTagTypeParagraph, ^{ drawText(hebrew, 72, 610, NO); }); });
    element(CGPDFTagTypeParagraph, nil, ^{ content(CGPDFTagTypeParagraph, ^{ drawText(hebrew, 72, 580, YES); }); });
    // A paragraph, and a table, that go on over the page's end.
    element(CGPDFTagTypeParagraph, nil, ^{
        content(CGPDFTagTypeParagraph, ^{ drawText(@"A paragraph begins on page one", 72, 550, NO); });
        nextPage();
        content(CGPDFTagTypeParagraph, ^{ drawText(@"and ends on page two.", 72, 700, NO); });
    });
    element(CGPDFTagTypeTable, nil, ^{
        row(CGPDFTagTypeTableHeaderCell, @"Knot", @"Use", 660);
        row(CGPDFTagTypeTableDataCell, @"Bowline", @"A fixed loop", 640);
        nextPage();
        row(CGPDFTagTypeTableDataCell, @"Sheet bend", @"Two ropes", 700);
        row(CGPDFTagTypeTableDataCell, @"Reef knot", @"A parcel", 680);
    });
}

/// Draws the pages into `name` in `folder`, with the calls of macOS 27 or the older ones.
static int drawFile(NSString *folder, NSString *name, BOOL withNewCalls) {
    usesNewCalls = withNewCalls;
    context = CGPDFContextCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:name]], NULL, NULL);
    if (context == NULL) return 1;
    CGPDFContextBeginPage(context, NULL);
    element(CGPDFTagTypeDocument, nil, ^{ drawPages(); });
    CGPDFContextEndPage(context);
    CGPDFContextClose(context);
    CGContextRelease(context);
    printf("%s\n", name.UTF8String);
    return 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSString *command = argc == 3 ? @(argv[1]) : @"";
        if ([command isEqual:@"read"]) return readFile(@(argv[2]));
        if (![command isEqual:@"draw"]) {
            printf("pdf-tags-probe draw FOLDER | read FILE.pdf\n");
            return 2;
        }
        int status = drawFile(@(argv[2]), @"old-calls.pdf", NO);
        if (@available(macOS 27.0, *)) status |= drawFile(@(argv[2]), @"new-calls.pdf", YES);
        return status;
    }
}

// MARK: - Results
//
// December 26, 2026, macOS 27.2.1 (26B131), SDK 27.2.
//
// What the calls write (the file itself, read with `strings` and `qpdf --qdf`):
// - The older calls: roles, /Alt, /ActualText, and /Lang. Words that stand beside another element in theirs ("See " and
//   " for more.") are in no element, and neither is what a paragraph has after the page's end. The tree's /ParentTree names an
//   object that is not in the file, and no page has /StructParents, so no reader can go from a page's words to their
//   element. The link's annotation is in no element. There is no way to say that something is an artifact.
// - The calls of macOS 27: every word in its element, the parent tree, the link's annotation in its element, artifacts.
//   A picture's description is written as /AltText, a key PDF does not have (it is /Alt), so nothing reads it.
// - Neither writes what a header cell heads (/Scope), how a list is numbered, a link annotation's words (/Contents), the
//   document's language in the catalog, the tab order, or the request to show the title.
//
// What the engine reads, of any file:
// - An element that holds content itself is read on that content's page alone. The paragraph of new-calls.pdf ends with
//   page one: "and ends on page two." is in no element of page two. With each page's part in a span, and nothing held by the
//   paragraph itself, it is read on both. An export of TextMouth has it so.
// - A table is read on its first page alone. The rows it has on another page come out as other cells ("eef ", "not"), with
//   no words of the first page's. A table element for each page is read right.
// - A line's words come from its glyphs, in the order they were drawn, and /ActualText is not asked. The Hebrew line
//   drawn run by run in the order it is read is three lines of one word each; drawn from left to right it is one line.
