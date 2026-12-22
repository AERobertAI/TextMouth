import CoreGraphics

// MARK: - The Plain Areas of a Page

/// The plain areas of a comic's page (DR14): stretches of one colour, or of
/// one that changes slowly, up to the next line or edge drawn. The paper
/// around the panels and between them is one, and so is the inside of a
/// balloon or a caption, or an empty sky.
///
/// The page is looked at reduced to cells: small enough that a thin border
/// still parts two areas and a narrow gap between two panels is still one,
/// and few enough that a page takes milliseconds.
package struct PlainAreas {
    /// The most cells: a page of 2 by 3 is 516 of them wide, so that a gap of
    /// a hundredth of its width is five.
    private static let mostCells = 400_000
    /// The most a cell's red, green, or blue may differ, of 255, from its
    /// neighbour's in one area: more than a scan's grain does between cells,
    /// and less than a hairline's edge.
    private static let greatestStep = 14
    /// The most two colours may differ, a channel, to be the same: less than
    /// the thinnest border makes of a cell it runs through.
    private static let sameColour = 34

    /// One plain area: the box that holds it, in cells (its right and bottom
    /// edges just past its last ones), and its size and colour.
    package struct Area {
        fileprivate(set) var left: Int
        fileprivate(set) var top: Int
        fileprivate(set) var right: Int
        fileprivate(set) var bottom: Int
        /// How many cells it has.
        fileprivate(set) var cells = 0
        /// The red, green, and blue of all its cells, added up.
        fileprivate var sums = (red: 0, green: 0, blue: 0)

        /// The middle of its cells' red, green, and blue.
        fileprivate var colour: [Int] { [sums.red, sums.green, sums.blue].map { $0 / max(1, cells) } }

        /// Whether the area's box holds `box`.
        func holds(_ box: CGRect) -> Bool {
            CGFloat(left) <= box.minX && box.maxX <= CGFloat(right) && CGFloat(top) <= box.minY && box.maxY <= CGFloat(bottom)
        }
    }

    /// The page's size in cells.
    package let width: Int
    package let height: Int
    /// The areas, in the order of their topmost cells.
    package let areas: [Area]
    /// The area each cell belongs to, row by row from the top.
    private let areaOfCell: [Int32]
    /// The cells' colours, four bytes each (`PagePixels.bytes`).
    private let bytes: [UInt8]

    /// The plain areas of `picture`; nil when Core Graphics cannot draw it.
    package init?(of picture: CGImage) {
        guard let pixels = PagePixels(of: picture, atMost: Self.mostCells, inColour: true) else { return nil }
        let width = pixels.width, height = pixels.height
        var labels = JoinedLabels()
        var areaOfCell = [Int32](repeating: 0, count: width * height)
        var areas: [Area] = []
        pixels.bytes.withUnsafeBufferPointer { bytes in
            /// Whether two cells next to each other have nearly one colour.
            func isPlain(_ cell: Int, _ other: Int) -> Bool {
                abs(Int(bytes[4 * cell]) - Int(bytes[4 * other])) <= Self.greatestStep
                    && abs(Int(bytes[4 * cell + 1]) - Int(bytes[4 * other + 1])) <= Self.greatestStep
                    && abs(Int(bytes[4 * cell + 2]) - Int(bytes[4 * other + 2])) <= Self.greatestStep
            }
            // Whether each cell has nearly the colour of the one above it or below it, and to its left or its right.
            // Along a row, a border that leans a little grows darker and lighter as slowly as a sky does, but it has
            // another colour above it and below: only a cell that is plain both ways is part of an area.
            var isPlainDown = [Bool](repeating: false, count: width * height), isPlainAcross = isPlainDown
            for y in 0..<height {
                for x in 0..<width {
                    let cell = y * width + x
                    if x > 0, isPlain(cell, cell - 1) { isPlainAcross[cell] = true; isPlainAcross[cell - 1] = true }
                    if y > 0, isPlain(cell, cell - width) { isPlainDown[cell] = true; isPlainDown[cell - width] = true }
                }
            }
            for y in 0..<height {
                for x in 0..<width {
                    let cell = y * width + x
                    var label: Int32?
                    if x > 0, isPlainDown[cell], isPlainDown[cell - 1], isPlain(cell, cell - 1) { label = areaOfCell[cell - 1] }
                    if y > 0, isPlainAcross[cell], isPlainAcross[cell - width], isPlain(cell, cell - width) {
                        let above = areaOfCell[cell - width]
                        label = label.map { labels.join($0, above) } ?? above
                    }
                    areaOfCell[cell] = label ?? labels.add()
                }
            }

            // Each label's area, numbered as the areas are first met.
            var numbers = [Int32](repeating: -1, count: labels.count)
            for y in 0..<height {
                for x in 0..<width {
                    let cell = y * width + x
                    let root = Int(labels.root(of: areaOfCell[cell]))
                    if numbers[root] < 0 {
                        numbers[root] = Int32(areas.count)
                        areas.append(Area(left: x, top: y, right: x + 1, bottom: y + 1))
                    }
                    let number = Int(numbers[root])
                    areaOfCell[cell] = numbers[root]
                    areas[number].left = min(areas[number].left, x)
                    areas[number].right = max(areas[number].right, x + 1)
                    areas[number].bottom = y + 1
                    areas[number].cells += 1
                    areas[number].sums.red += Int(bytes[4 * cell])
                    areas[number].sums.green += Int(bytes[4 * cell + 1])
                    areas[number].sums.blue += Int(bytes[4 * cell + 2])
                }
            }
        }
        self.width = width
        self.height = height
        self.areas = areas
        self.areaOfCell = areaOfCell
        bytes = pixels.bytes
    }

    /// The number of the area the cell at (`x`, `y`) belongs to.
    package func area(atX x: Int, y: Int) -> Int { Int(areaOfCell[y * width + x]) }

    /// Whether an area is the page's own ground, rather than something drawn
    /// on it: it reaches the page's edge, or spans half of the page.
    package func isGround(_ area: Area) -> Bool {
        area.left == 0 || area.top == 0 || area.right == width || area.bottom == height
            || 2 * (area.right - area.left) * (area.bottom - area.top) >= width * height
    }

    /// Which cells, row by row from the top, are the page's paper around its
    /// panels and between them.
    ///
    /// That is the page's margin, the area that has at least half of its edge.
    /// Where panels run off the page, the gaps between them reach its edge
    /// too: areas of the margin's colour, or white, or black, and long and
    /// thin (`isGap(_:)`). From these the paper goes on into gaps too narrow
    /// for a cell of their own, up to the panels' borders, but never through a
    /// break in a border into a white panel.
    package func paper() -> [Bool] {
        var onEdge: [Int: Int] = [:]
        for x in 0..<width { for y in [0, height - 1] { onEdge[area(atX: x, y: y), default: 0] += 1 } }
        for y in 0..<height { for x in [0, width - 1] { onEdge[area(atX: x, y: y), default: 0] += 1 } }
        let margin = onEdge.max { ($0.value, $1.key) < ($1.value, $0.key) }.flatMap { $0.value >= width + height ? $0.key : nil }
        let colours = [[0, 0, 0], [255, 255, 255]] + (margin.map { [areas[$0].colour] } ?? [])
        let isPaper = areas.enumerated().map { number, area in
            number == margin || (isGround(area) && isGap(area) && colours.contains { colour in
                zip(colour, area.colour).allSatisfy { abs($0 - $1) <= Self.sameColour }
            })
        }

        var paper = areaOfCell.map { isPaper[Int($0)] }
        // From each cell of paper to the cells beside it that have nearly its colour, and on from those.
        var reached = paper.indices.filter { paper[$0] }.map { (cell: $0, from: $0) }
        while let (cell, from) = reached.popLast() {
            let x = cell % width
            for next in [x > 0 ? cell - 1 : -1, x + 1 < width ? cell + 1 : -1, cell - width, cell + width]
            where next >= 0 && next < paper.count && !paper[next] && isThin(areas[Int(areaOfCell[next])]) && isNear(next, from) {
                paper[next] = true
                reached.append((next, from))
            }
        }
        return paper
    }

    /// Whether `area` may be a gap between panels, or several that meet: thin,
    /// unlike a white panel that runs off the page, and a tenth of the page
    /// long, unlike the white between a drawing's lines or dots that do.
    private func isGap(_ area: Area) -> Bool {
        10 * max(area.right - area.left, area.bottom - area.top) >= width + height && isThin(area)
    }

    /// Whether `area` is thin, or a net of thin ones.
    private func isThin(_ area: Area) -> Bool {
        let across = area.right - area.left, down = area.bottom - area.top
        return 40 * min(across, down) <= width + height || 4 * area.cells <= across * down
    }

    /// Whether two cells have nearly one colour, wherever they are.
    private func isNear(_ cell: Int, _ other: Int) -> Bool {
        (0..<3).allSatisfy { abs(Int(bytes[4 * cell + $0]) - Int(bytes[4 * other + $0])) <= Self.sameColour }
    }

    /// The number of the plain area that `box`, a line of print in cells,
    /// stands in: the one most of the cells between its letters and just
    /// around them belong to; nil when it does not hold the line, as over a
    /// drawing. A recognized line's box is somewhat larger than its print, and
    /// may reach over the outline of a tight balloon.
    package func area(around box: CGRect) -> Int? {
        let cells = box.insetBy(dx: -1, dy: -1).intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !cells.isNull else { return nil }
        var counts: [Int: Int] = [:]
        for y in Int(cells.minY)..<Int(cells.maxY) {
            for x in Int(cells.minX)..<Int(cells.maxX) { counts[area(atX: x, y: y), default: 0] += 1 }
        }
        let print = box.insetBy(dx: min(box.width, box.height) / 4, dy: box.height / 4)
        return counts.max { ($0.value, $1.key) < ($1.value, $0.key) }.flatMap { areas[$0.key].holds(print) ? $0.key : nil }
    }
}
