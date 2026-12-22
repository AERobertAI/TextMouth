import CoreGraphics
import Foundation

// MARK: - Rows Set Apart

/// A picture made to be read: rows of letters cut out of a page, made level,
/// and set one under another with room between them, so that text recognition
/// reads each as a line of its own however close they stand on the page. A
/// long row may be cut into parts, which are set one under another too. Ink
/// of the rows above and below that reaches into a row's cut is left out.
package struct RowSheet {
    /// The most pixels of one sheet, of one byte each: a page as the iPhone
    /// decodes it.
    private static let maximumPixels: CGFloat = 4_000_000
    /// How high a sheet is at most, in its pixels: on higher ones, as short
    /// rows made them, Vision read three words in four; on these, nearly all.
    private static let greatestHeight: CGFloat = 3_600
    /// The most sheets made of one page: more rows than any page prints, and
    /// an end to the time a drawing full of small shapes may take.
    private static let mostSheets = 12
    /// The height a row's letters are brought to on a sheet, in its pixels:
    /// type of about 30 pixels, which Vision reads well. Smaller print is
    /// enlarged, up to `greatestEnlargement`, and larger print reduced.
    private static let letterHeight: CGFloat = 15
    private static let greatestEnlargement: CGFloat = 2
    /// The room between two rows, and around them, in the letter height.
    private static let room: CGFloat = 1.6
    /// How much of the page is cut out past the ends of a row's print, in the
    /// letter height: enough for a period or a quotation mark.
    private static let endRoom: CGFloat = 1

    /// The picture to read.
    package let image: CGImage
    /// Where each row, or part of one, stands on the sheet.
    private let strips: [Strip]
    /// The size of the page's map.
    private let pageSize: CGSize

    /// Where one row, or a part of it, stands on a sheet.
    private struct Strip {
        /// The row's number among the page's rows.
        let row: Int
        /// The strip's top and bottom, in the sheet's pixels from the top.
        let top: CGFloat
        let bottom: CGFloat
        /// Maps a point of the sheet to the page's map, both in pixels from
        /// the top left.
        let toPage: CGAffineTransform
    }

    /// How the rows of `print` that `numbers` name, in their order, are laid
    /// out on sheets: none for no rows. A row that `partings` has places for
    /// is cut there into parts. Each sheet is made when it is read
    /// (`init(_:from:)`), so that a page never holds more than one.
    package static func layouts(ofRows numbers: [Int], partedAt partings: [Int: [CGFloat]] = [:], of print: PagePrint) -> [Layout] {
        guard !numbers.isEmpty else { return [] }
        var bands = PageBands()
        for (number, row) in print.rows.enumerated() { bands.add(number, from: row.top, to: row.bottom) }
        let cuts = numbers.flatMap { number in
            let row = print.rows[number], room = endRoom * row.letterHeight
            let ends = [row.left - room] + (partings[number] ?? []) + [row.right + room]
            return zip(ends, ends.dropFirst()).map { Cut(row: number, from: $0, to: $1, of: print.rows, filedIn: bands) }
        }

        var layouts = [Layout()]
        for cut in cuts {
            let size = layouts[layouts.count - 1].size(adding: cut)
            if !layouts[layouts.count - 1].cuts.isEmpty, size.width * size.height > maximumPixels || size.height > greatestHeight {
                guard layouts.count < mostSheets else { break }
                layouts.append(Layout())
            }
            layouts[layouts.count - 1].add(cut)
        }
        return layouts
    }

    /// The lines `read` on this sheet, each with the number of the row it
    /// belongs to among the page's, and its box where it stands on the page.
    package func placed(_ read: [RecognizedTextLine]) -> [(row: Int, line: RecognizedTextLine)] {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        return read.compactMap { line in
            let box = line.normalizedBounds
            let middle = (1 - box.midY) * height
            guard let strip = strips.first(where: { $0.top <= middle && middle < $0.bottom }) else { return nil }
            /// The point at (`x`, `y`) of the sheet as one of the page, both as fractions from the bottom left.
            func onPage(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                let point = CGPoint(x: x * width, y: (1 - y) * height).applying(strip.toPage)
                return CGPoint(x: point.x / pageSize.width, y: 1 - point.y / pageSize.height)
            }
            var placed = line
            let corners = LineCorners(
                topLeft: onPage(box.minX, box.maxY), topRight: onPage(box.maxX, box.maxY),
                bottomRight: onPage(box.maxX, box.minY), bottomLeft: onPage(box.minX, box.minY)
            )
            placed.corners = corners
            placed.normalizedBounds = corners.bounds
            return (strip.row, placed)
        }
    }

    // MARK: - What Is Cut Out

    /// What is cut out of the page for one row, or a part of it: a level strip
    /// along its baseline that holds its letters whole, in the map's pixels.
    fileprivate struct Cut {
        /// The row's number among the page's rows.
        let number: Int
        let row: LetterRow
        /// The rows whose ink may reach into the strip.
        let neighbours: [LetterRow]
        /// Where the strip begins on the baseline.
        let origin: CGPoint
        /// The angle the row leans by, clockwise.
        let angle: CGFloat
        let width: CGFloat
        /// How far the strip reaches over and under the baseline.
        let above: CGFloat
        let below: CGFloat
        /// How many of the sheet's pixels one of the map's becomes.
        let enlargement: CGFloat
        /// The room around the row on the sheet.
        let room: CGFloat

        var sheetWidth: CGFloat { width * enlargement + 2 * room }
        var sheetHeight: CGFloat { (above + below) * enlargement + room }

        /// The cut from `left` to `right` for the row `number` of `rows`, which
        /// `bands` holds: high enough for tall letters and deep enough for
        /// those that hang, whether or not the row has any that stand free.
        init(row number: Int, from left: CGFloat, to right: CGFloat, of rows: [LetterRow], filedIn bands: PageBands) {
            let row = rows[number], height = row.letterHeight
            self.number = number
            self.row = row
            neighbours = bands.numbers(from: row.top - Int(2 * height), to: row.bottom + Int(2 * height))
                .map { rows[$0] }.filter { abs(row.drop(to: $0)) > height / 2 }
            origin = CGPoint(x: left, y: row.baseline(at: left))
            angle = atan(row.slope)
            width = (right - left) / cos(angle)
            above = max(row.ascent, 1.5 * height) + 0.15 * height
            below = min(max(row.descent, 0.4 * height), 0.65 * height) + 0.15 * height
            enlargement = min(greatestEnlargement, RowSheet.letterHeight / height)
            room = RowSheet.room * height * enlargement
        }

        /// The rows of pixels in which `piece` belongs to this cut. A piece
        /// belongs to the row whose middle is nearest to its own, whole. One
        /// that reaches the middle of two rows is letters of both run
        /// together, and is parted halfway between them.
        func pixelRows(of piece: PagePieces.Piece) -> Range<Int> {
            let x = piece.center.x, own = row.middle(at: x)
            let extent = CGFloat(piece.top)...CGFloat(piece.bottom)
            var kept = piece.top..<piece.bottom
            for other in neighbours where x >= other.left - row.letterHeight && x <= other.right + row.letterHeight {
                let middle = other.middle(at: x)
                if extent.contains(own) {
                    guard extent.contains(middle) else { continue }
                    let halfway = Int((own + middle) / 2)
                    kept = kept.clamped(to: middle < own ? halfway..<piece.bottom : piece.top..<halfway)
                } else if abs(middle - piece.center.y) < abs(own - piece.center.y) {
                    return 0..<0
                }
            }
            return kept
        }
    }

    // MARK: - Laying a Sheet Out

    /// The cuts one sheet will hold, and the size they give it.
    package struct Layout {
        fileprivate private(set) var cuts: [Cut] = []
        fileprivate private(set) var size = CGSize.zero

        /// The size the sheet has with `cut` on it as well.
        fileprivate func size(adding cut: Cut) -> CGSize {
            CGSize(width: max(size.width, cut.sheetWidth), height: (cuts.isEmpty ? cut.room : size.height) + cut.sheetHeight)
        }

        /// Puts `cut` under those the sheet has.
        fileprivate mutating func add(_ cut: Cut) {
            size = size(adding: cut)
            cuts.append(cut)
        }
    }

    /// The sheet `layout` lays out, of the page `print` is on; nil when it
    /// cannot be drawn.
    package init?(_ layout: Layout, from print: PagePrint) {
        let size = CGSize(width: layout.size.width.rounded(.up), height: layout.size.height.rounded(.up))
        guard let first = layout.cuts.first, let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.interpolationQuality = .high

        let page = CGRect(x: 0, y: 0, width: print.ink.width, height: print.ink.height)
        // Core Graphics counts from the bottom, the map and the strips from the top.
        let upsideDown = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height)
        var strips: [Strip] = []
        var top = first.room
        for cut in layout.cuts {
            // From the map to the sheet: the strip's origin to its place, made level.
            let toSheet = CGAffineTransform(translationX: -cut.origin.x, y: -cut.origin.y)
                .concatenating(CGAffineTransform(rotationAngle: -cut.angle))
                .concatenating(CGAffineTransform(scaleX: cut.enlargement, y: cut.enlargement))
                .concatenating(CGAffineTransform(translationX: cut.room, y: top + cut.above * cut.enlargement))
            let strip = CGRect(x: cut.room, y: top, width: cut.width * cut.enlargement, height: (cut.above + cut.below) * cut.enlargement)
            let toPage = toSheet.inverted()
            // The part of the page the strip shows, with a little more for the smoothing at its edges.
            let shown = strip.applying(toPage).insetBy(dx: -2, dy: -2).integral.intersection(page)
            if !shown.isEmpty, let part = Self.picture(of: shown, for: cut, from: print) {
                context.saveGState()
                context.clip(to: strip.applying(upsideDown))
                context.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: shown.minX, ty: shown.maxY)
                    .concatenating(toSheet).concatenating(upsideDown))
                context.draw(part, in: CGRect(origin: .zero, size: shown.size))
                context.restoreGState()
            }
            strips.append(Strip(row: cut.number, top: top - cut.room / 2, bottom: strip.maxY + cut.room / 2, toPage: toPage))
            top += cut.sheetHeight
        }
        guard let image = context.makeImage() else { return nil }
        self.image = image
        self.strips = strips
        pageSize = page.size
    }

    /// The part `area` of the page `print` is on, in grays, with the ink that
    /// is not `cut`'s painted over as paper; nil when it cannot be made.
    private static func picture(of area: CGRect, for cut: Cut, from print: PagePrint) -> CGImage? {
        let ink = print.ink
        let columns = Int(area.minX)..<Int(area.maxX), rows = Int(area.minY)..<Int(area.maxY)
        var grays: [UInt8] = []
        grays.reserveCapacity(columns.count * rows.count)
        // Which rows of pixels each piece keeps, from when it is first met.
        var kept: [Int: Range<Int>] = [:]
        for y in rows {
            let start = grays.count
            grays += ink.grays[(y * ink.width + columns.lowerBound)..<(y * ink.width + columns.upperBound)]
            print.pieces.forEachStretch(onRow: y, in: columns) { piece, stretch in
                let keptRows = kept[piece] ?? cut.pixelRows(of: print.pieces.pieces[piece])
                kept[piece] = keptRows
                guard !keptRows.contains(y) else { return }
                // The soft edge of a letter, a pixel each way, goes with it, unless it is another letter's ink.
                for x in max(columns.lowerBound, stretch.lowerBound - 1)..<min(columns.upperBound, stretch.upperBound + 1)
                where stretch.contains(x) || ink.pixels[y * ink.width + x] == 0 {
                    grays[start + x - columns.lowerBound] = ink.paper(atX: x, y: y)
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(grays) as CFData) else { return nil }
        return CGImage(
            width: columns.count, height: rows.count, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: columns.count,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }
}
