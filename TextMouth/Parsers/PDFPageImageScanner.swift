import CoreGraphics
import Foundation

/// Finds where a PDF page draws images, by reading the page's content
/// stream rather than its pixels.
///
/// The PDF parser asks this so it can run text recognition (OCR) only where
/// a page shows a picture: the text embedded in the PDF is read directly and
/// always kept, and OCR is needed only for text that exists as pixels, such
/// as a scanned page, a photographed sign, or a chart saved as an image
/// (TODO T09).
///
/// Every way a page can place an image is followed: an image XObject drawn
/// with `Do`, an inline image (`BI` … `ID` … `EI`), and images inside form
/// XObjects, which may nest. Each image fills the unit square of the image
/// space that the current transformation matrix maps onto the page, so the
/// scanner tracks that matrix through `q`, `Q`, and `cm`, and through each
/// form's own `/Matrix`.
///
/// Clipping paths are not followed, so an image clipped to part of itself
/// is reported at its full size. A caller that renders the page there, as the
/// parser does, still sees only what the page shows.
package enum PDFPageImageScanner {
    /// How deeply form XObjects may nest before the scanner stops entering
    /// them. Real documents nest a few levels at most; the limit stops a
    /// damaged file whose form draws itself from recursing forever.
    package static let maximumFormDepth = 8

    /// The rectangle each image on `page` occupies, in the page's default
    /// user space (the coordinates of its media box, before the page's
    /// rotation), in the order the page draws them. An image drawn through a
    /// rotated or skewed matrix is reported as the smallest upright
    /// rectangle that holds it. Empty when the page draws no images, or in
    /// the unlikely case that Core Graphics cannot set up a scan, which
    /// leaves the page to be read from its embedded text alone.
    package static func imageRects(on page: CGPDFPage) -> [CGRect] {
        checkedImageRects(on: page, forDescription: false) ?? []
    }

    /// The description renderer draws the entire page into a clipped
    /// context. One unsafe resource therefore rules out every crop.
    package static func checkedImageRects(on page: CGPDFPage, forDescription: Bool = true) -> [CGRect]? {
        guard let operators = makeOperatorTable() else { return nil }
        defer { CGPDFOperatorTableRelease(operators) }
        let state = ScanState(operators: operators, forDescription: forDescription)
        let contentStream = CGPDFContentStreamCreateWithPage(page)
        defer { CGPDFContentStreamRelease(contentStream) }
        scan(contentStream, namingResourcesWith: contentStream, state: state)
        return state.refused ? nil : state.imageRects
    }

    // MARK: - Scanning

    /// Runs every operator in `contentStream` through the scan's operator
    /// table, recording images in `state`. The XObjects that
    /// `contentStream` draws are looked up in `resourceStream`'s resources:
    /// its own, or, for a form without resources, those of the stream that
    /// drew the form.
    private static func scan(
        _ contentStream: CGPDFContentStreamRef,
        namingResourcesWith resourceStream: CGPDFContentStreamRef,
        state: ScanState
    ) {
        state.resourceStreams.append(resourceStream)
        defer { state.resourceStreams.removeLast() }
        let info = Unmanaged.passUnretained(state).toOpaque()
        let scanner = CGPDFScannerCreate(contentStream, state.operators, info)
        defer { CGPDFScannerRelease(scanner) }
        if !CGPDFScannerScan(scanner), state.forDescription { state.refused = true }
    }

    /// The operators that matter for finding images. Every other operator
    /// is skipped by the scanner without a callback. Each callback recovers
    /// the scan's `ScanState` from the scanner's info pointer, because a C
    /// callback cannot capture it; for the same reason the callbacks name
    /// this type's helpers explicitly instead of capturing `Self`. Nil when
    /// Core Graphics cannot create the table.
    private static func makeOperatorTable() -> CGPDFOperatorTableRef? {
        guard let table = CGPDFOperatorTableCreate() else { return nil }
        // q: save the graphics state, which includes the matrix.
        CGPDFOperatorTableSetCallback(table, "q") { _, info in
            PDFPageImageScanner.state(from: info)?.saveGraphicsState()
        }
        // Q: restore the matrix saved by the matching q.
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in
            PDFPageImageScanner.state(from: info)?.restoreGraphicsState()
        }
        // cm: concatenate a matrix onto the current transformation matrix.
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
            guard let state = PDFPageImageScanner.state(from: info),
                  let matrix = PDFPageImageScanner.popMatrix(from: scanner) else { return }
            state.concatenate(matrix)
        }
        // Do: draw a named XObject, an image or a form.
        CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in // l10n: no (a PDF dictionary key, not interface text)
            guard let state = PDFPageImageScanner.state(from: info) else { return }
            PDFPageImageScanner.drawXObject(from: scanner, with: state)
        }
        // EI ends an inline image, which, like an image XObject, fills the
        // unit square under the current matrix.
        CGPDFOperatorTableSetCallback(table, "EI") { scanner, info in
            guard let state = PDFPageImageScanner.state(from: info) else { return }
            var stream: CGPDFStreamRef?
            if state.forDescription { CGPDFScannerPopStream(scanner, &stream) }
            state.recordImage(stream.flatMap { CGPDFStreamGetDictionary($0) })
        }
        return table
    }

    /// The scan state that `info` points to.
    private static func state(from info: UnsafeMutableRawPointer?) -> ScanState? {
        guard let info else { return nil }
        return Unmanaged<ScanState>.fromOpaque(info).takeUnretainedValue()
    }

    /// The six operands of `cm` (or of a form's `/Matrix`) as a transform.
    /// The scanner's stack holds them last-first, so `f` is popped first.
    /// Nil when an operand is missing or is not a number.
    private static func popMatrix(from scanner: CGPDFScannerRef) -> CGAffineTransform? {
        var values = [CGPDFReal](repeating: 0, count: 6)
        for index in stride(from: 5, through: 0, by: -1) {
            guard CGPDFScannerPopNumber(scanner, &values[index]) else { return nil }
        }
        return CGAffineTransform(
            a: values[0], b: values[1], c: values[2], d: values[3], tx: values[4], ty: values[5]
        )
    }

    /// Handles `Do`: records an image XObject, or scans a form XObject's
    /// own content with the form's matrix applied. Other XObjects
    /// (PostScript, or a damaged entry) draw no image.
    private static func drawXObject(from scanner: CGPDFScannerRef, with state: ScanState) {
        guard !state.refused else { return }
        var namePointer: UnsafePointer<CChar>?
        guard CGPDFScannerPopName(scanner, &namePointer), let namePointer else { return }
        let contentStream = state.resourceStreams.last ?? CGPDFScannerGetContentStream(scanner)
        guard let object = CGPDFContentStreamGetResource(contentStream, "XObject", namePointer) else { // l10n: no (a PDF dictionary key)
            if state.forDescription { state.refused = true }
            return
        }
        var stream: CGPDFStreamRef?
        guard CGPDFObjectGetValue(object, .stream, &stream), let stream,
              let dictionary = CGPDFStreamGetDictionary(stream) else {
            if state.forDescription { state.refused = true }
            return
        }

        switch name(for: "Subtype", in: dictionary) { // l10n: no (a PDF dictionary key, not interface text)
        case "Image": // l10n: no (a PDF dictionary key, not interface text)
            state.recordImage(dictionary)
        case "Form": // l10n: no (a PDF dictionary key, not interface text)
            scanForm(stream, dictionary: dictionary, parent: contentStream, with: state)
        default:
            break
        }
    }

    /// Scans a form XObject's content as part of the page: its `/Matrix`
    /// maps form space onto the space the form was drawn in, and its
    /// graphics state is restored afterwards, as `Do` requires. A form
    /// without its own `/Resources` uses the resources of the stream that
    /// draws it (`parent`), as older PDFs expect.
    private static func scanForm(
        _ stream: CGPDFStreamRef,
        dictionary: CGPDFDictionaryRef,
        parent: CGPDFContentStreamRef,
        with state: ScanState
    ) {
        guard state.formDepth < maximumFormDepth, !state.forDescription || state.formsLeft > 0 else {
            if state.forDescription { state.refused = true }
            return
        }
        if state.forDescription { state.formsLeft -= 1 }

        var resources: CGPDFDictionaryRef?
        let hasOwnResources = CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources) // l10n: no (a PDF dictionary key, not interface text)
        // A stream needs some dictionary as its resources; the form's own
        // dictionary stands in when it has none, and lookups then go to
        // the parent stream instead (see `scan`).
        let formStream = CGPDFContentStreamCreateWithStream(stream, resources ?? dictionary, parent)
        defer { CGPDFContentStreamRelease(formStream) }

        state.saveGraphicsState()
        state.formDepth += 1
        if let matrix = formMatrix(in: dictionary) {
            state.concatenate(matrix)
        }
        scan(formStream, namingResourcesWith: hasOwnResources ? formStream : parent, state: state)
        state.formDepth -= 1
        state.restoreGraphicsState()
    }

    /// A form's `/Matrix`, or nil when it has none (the identity) or the
    /// entry is not six numbers.
    private static func formMatrix(in dictionary: CGPDFDictionaryRef) -> CGAffineTransform? {
        var array: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "Matrix", &array), let array, // l10n: no (a PDF dictionary key, not interface text)
              CGPDFArrayGetCount(array) == 6 else { return nil }
        var values = [CGPDFReal](repeating: 0, count: 6)
        for index in 0..<6 {
            guard CGPDFArrayGetNumber(array, index, &values[index]) else { return nil }
        }
        return CGAffineTransform(
            a: values[0], b: values[1], c: values[2], d: values[3], tx: values[4], ty: values[5]
        )
    }

    /// The name stored under `key` in `dictionary`, such as "Image" for
    /// `/Subtype /Image`; nil when the entry is missing or not a name.
    private static func name(for key: String, in dictionary: CGPDFDictionaryRef) -> String? {
        var value: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(dictionary, key, &value), let value else { return nil }
        return String(cString: value)
    }

    // MARK: - State

    /// What the scan has learned so far: the current transformation matrix,
    /// the matrices saved by `q`, how deep inside forms it is, and the
    /// images found, with the operator table that the page and every form
    /// on it are scanned with. A class, so the operator callbacks can reach
    /// it through the scanner's info pointer.
    private final class ScanState {
        /// The callbacks every content stream of the page is scanned with.
        let operators: CGPDFOperatorTableRef
        /// The current transformation matrix: image or form space to the
        /// page's default user space.
        var matrix = CGAffineTransform.identity
        /// Matrices saved by `q` (and around each form), restored by `Q`.
        var savedMatrices: [CGAffineTransform] = []
        /// How many form XObjects enclose the operator being scanned.
        var formDepth = 0
        /// For each stream being scanned, outermost first, the content
        /// stream whose resources name the XObjects it draws.
        var resourceStreams: [CGPDFContentStreamRef] = []
        /// Each image's rectangle in default user space, in drawing order.
        var imageRects: [CGRect] = []

        /// In addition to depth, bound repeated form references, the
        /// graphics stack, and the total decoded size of image resources.
        let forDescription: Bool
        var refused = false
        var formsLeft = 4_096
        var pixelsLeft = 16_000_000

        /// A scan using `operators` for every stream it reads.
        init(operators: CGPDFOperatorTableRef, forDescription: Bool) {
            self.operators = operators
            self.forDescription = forDescription
        }

        /// `q`: remember the current matrix.
        func saveGraphicsState() {
            if forDescription, savedMatrices.count >= 4_096 { refused = true; return }
            savedMatrices.append(matrix)
        }

        /// `Q`: return to the matrix the matching `q` saved. An unbalanced
        /// `Q`, which damaged files contain, leaves the matrix as it is.
        func restoreGraphicsState() {
            guard let saved = savedMatrices.popLast() else { return }
            matrix = saved
        }

        /// `cm`: the new matrix maps through `transform` first, then
        /// through the current matrix.
        func concatenate(_ transform: CGAffineTransform) {
            matrix = transform.concatenating(matrix)
        }

        /// A mask is another bitmap, even when only its parent image
        /// has a drawing operator. Bound nested and cyclic masks too.
        private func admit(_ dictionary: CGPDFDictionaryRef, depth: Int = 0) -> Bool {
            var width = 0, height = 0
            guard depth < 4,
                  CGPDFDictionaryGetInteger(dictionary, "Width", &width) || CGPDFDictionaryGetInteger(dictionary, "W", &width), // l10n: no (PDF keys)
                  CGPDFDictionaryGetInteger(dictionary, "Height", &height) || CGPDFDictionaryGetInteger(dictionary, "H", &height), // l10n: no (PDF keys)
                  width > 0, height > 0, max(width, height) <= 65_535, width <= pixelsLeft / height else { return false }
            pixelsLeft -= width * height
            for key in ["SMask", "Mask"] { // l10n: no (PDF keys)
                var mask: CGPDFStreamRef?
                guard CGPDFDictionaryGetStream(dictionary, key, &mask) else { continue }
                guard let mask, let child = CGPDFStreamGetDictionary(mask), admit(child, depth: depth + 1) else { return false }
            }
            return true
        }

        /// Records an image, which always fills the unit square of image
        /// space. An image squeezed to no area (a degenerate matrix) shows
        /// nothing and is not recorded.
        func recordImage(_ dictionary: CGPDFDictionaryRef?) {
            if forDescription {
                guard !refused, imageRects.count < 4_096, let dictionary, admit(dictionary) else {
                    refused = true
                    return
                }
            }
            let rect = CGRect(x: 0, y: 0, width: 1, height: 1).applying(matrix).standardized
            guard rect.width > 0, rect.height > 0, rect.isFinite else { return }
            imageRects.append(rect)
        }
    }
}

private extension CGRect {
    /// Whether every coordinate is a finite number, as a malformed matrix
    /// with an infinite or NaN entry would not give.
    var isFinite: Bool {
        origin.x.isFinite && origin.y.isFinite && size.width.isFinite && size.height.isFinite
    }
}
