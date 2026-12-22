import CoreGraphics
import TextMouthBase

// MARK: - The Order of the Story

/// Puts the balloons of a comic's page in the order of its story (DR14).
///
/// The page is cut in two along the gaps between its panels, and each part cut
/// again, until no gap parts its balloons: a cut from side to side first,
/// since the panels of one tier are read before the next tier, and where there
/// is none, as beside a tall panel, a cut from top to bottom. The balloons
/// left in one part are in one panel, and are read from its top, those side by
/// side from the side the comic is read from. A picture of two pages side by
/// side is cut between them before all else.
///
/// A cut follows a gap where it leans, slants, or steps a little, and goes on
/// through what reaches across it: a balloon at little cost, and a drawing at
/// more. It is the way through the page's cells that costs the least.
struct ComicPageOrder {
    /// What a cut pays for each cell it runs through: nothing in a gap. To
    /// step aside anywhere but in a gap costs it as much again as a drawing, so
    /// that it steps around the corner of a panel, and not around a balloon.
    private static let balloonCost: Int32 = 1
    private static let drawingCost: Int32 = 4
    /// The greatest cost of a cut, as a share of what one through a drawing
    /// all the way would pay: less than one between two balloons all the way.
    /// And that of one that is sure to follow a gap, though a wide balloon lies
    /// across it.
    private static let greatestShare = 0.2
    private static let cleanShare = 0.1
    /// How much more a cut from side to side may cost than one from top to
    /// bottom and still come first: a drawing that breaks out of its panel is
    /// cut through, and a tall panel is not.
    private static let preferenceForTiers = 0.15

    /// The balloons, in the order of the story.
    let balloons: [ComicBalloon]

    /// Orders `balloons`, which stand on the page whose plain areas are
    /// `areas`.
    init(of balloons: [ComicBalloon], on areas: PlainAreas, reading direction: ComicPage.Direction) {
        let page = Page(of: balloons, on: areas, reading: direction)
        self.balloons = page.ordered(onPageOf: areas).map { balloons[$0] }
    }

    // MARK: - Parts of the Page

    /// Which way a cut runs.
    private enum Course { case acrossThePage, downThePage }

    /// A way through a part of the page, from one side of it to the other.
    private struct Way {
        let course: Course
        /// Where it runs: the row in each of the part's columns, or the
        /// column in each of its rows.
        let places: [Int]
        /// Its cost, as a share of that of one through a drawing all the way.
        let share: Double
    }

    /// A part of the page that cuts have set apart: a box, in cells, and in
    /// each column of cells the rows, and in each row the columns, that the
    /// cuts left to it.
    private struct Part {
        var columns: Range<Int>
        var rows: Range<Int>
        var rowsInColumn: [Range<Int>]
        var columnsInRow: [Range<Int>]

        /// The whole page.
        init(ofPage areas: PlainAreas) {
            columns = 0..<areas.width
            rows = 0..<areas.height
            rowsInColumn = Array(repeating: rows, count: areas.width)
            columnsInRow = Array(repeating: columns, count: areas.height)
        }

        /// How many cells its box has.
        var size: Int { columns.count * rows.count }

        /// What of the part is above `way`, or to its left.
        func before(_ way: Way) -> Part { kept(way) { $0.clamped(to: Int.min..<$1) } }

        /// What of the part is below `way`, or to its right.
        func after(_ way: Way) -> Part { kept(way) { $0.clamped(to: $1..<Int.max) } }

        /// The part with each stretch that `way` crosses cut by `cut` at the
        /// place it is crossed.
        private func kept(_ way: Way, _ cut: (Range<Int>, Int) -> Range<Int>) -> Part {
            var part = self
            // Its box, as far as any of its stretches reaches.
            let ends = [way.places.min() ?? 0, way.places.max() ?? 0]
            switch way.course {
            case .acrossThePage:
                part.rows = ends.map { cut(rows, $0) }.max { $0.count < $1.count } ?? rows
                for (x, place) in zip(columns, way.places) { part.rowsInColumn[x] = cut(rowsInColumn[x], place) }
            case .downThePage:
                part.columns = ends.map { cut(columns, $0) }.max { $0.count < $1.count } ?? columns
                for (y, place) in zip(rows, way.places) { part.columnsInRow[y] = cut(columnsInRow[y], place) }
            }
            return part
        }
    }

    // MARK: - Cutting

    /// The page as it is cut up.
    private struct Page {
        private let width: Int
        /// What a cut pays in each cell, row by row from the top.
        private let costs: [Int32]
        /// Where the balloons' print is, in cells, and the balloons whole,
        /// about half a line's height larger each way.
        private let boxes: [CGRect]
        private let outlines: [CGRect]
        private let direction: ComicPage.Direction

        init(of balloons: [ComicBalloon], on areas: PlainAreas, reading direction: ComicPage.Direction) {
            let width = areas.width
            var costs = areas.paper().map { $0 ? 0 : drawingCost }
            // A balloon reaches about a line's height past its print.
            for balloon in balloons {
                let whole = balloon.box.insetBy(dx: -balloon.lineHeight, dy: -balloon.lineHeight)
                    .intersection(CGRect(x: 0, y: 0, width: width, height: areas.height))
                guard !whole.isNull else { continue }
                for y in Int(whole.minY)..<Int(whole.maxY) {
                    for x in Int(whole.minX)..<Int(whole.maxX) { costs[y * width + x] = min(costs[y * width + x], balloonCost) }
                }
            }
            self.width = width
            self.costs = costs
            self.direction = direction
            boxes = balloons.map(\.box)
            outlines = balloons.map { $0.box.insetBy(dx: -$0.lineHeight / 2, dy: -$0.lineHeight / 2) }
        }

        /// All the balloons in the order of the story.
        func ordered(onPageOf areas: PlainAreas) -> [Int] {
            let whole = Part(ofPage: areas), numbers = Array(boxes.indices)
            guard let fold = foldOfTwoPages() else { return ordered(numbers, in: whole) }
            let way = Way(course: .downThePage, places: Array(repeating: fold, count: whole.rows.count), share: 0)
            let isOnLeft = { (number: Int) in boxes[number].midX < CGFloat(fold) }
            let left = ordered(numbers.filter(isOnLeft), in: whole.before(way))
            let right = ordered(numbers.filter { !isOnLeft($0) }, in: whole.after(way))
            return direction == .rightToLeft ? right + left : left + right
        }

        /// The column two pages in one picture meet in; nil for one page. The
        /// picture is wider than high, and has the margins of both pages in its
        /// middle, wider together than a gap between two panels.
        private func foldOfTwoPages() -> Int? {
            let height = costs.count / width
            guard width > height else { return nil }
            let paper = (width * 9 / 20..<width * 11 / 20).filter { x in
                10 * (0..<height).filter { costs[$0 * width + x] == 0 }.count >= 9 * height
            }
            return 40 * paper.count >= width ? paper[paper.count / 2] : nil
        }

        /// `numbers`, the balloons in `part`, in the order of the story.
        private func ordered(_ numbers: [Int], in part: Part) -> [Int] {
            guard numbers.count > 1 else { return numbers }
            let courses = [ways(through: part, .acrossThePage, between: numbers), ways(through: part, .downThePage, between: numbers)]
            let cut = courses.compactMap(\.cut).min { cost(of: $0.way) < cost(of: $1.way) }
            if cut.map({ $0.way.share > cleanShare }) ?? true {
                // The gaps between the panels here may end where panels without a balloon begin.
                let smaller = courses.reduce(part) { part, ways in
                    let after = ways.before.map(part.after) ?? part
                    return ways.after.map(after.before) ?? after
                }
                // Smaller by a twentieth at least, so that this comes to an end.
                if 20 * smaller.size < 19 * part.size { return ordered(numbers, in: smaller) }
            }
            guard let cut else { return inOnePanel(numbers) }
            let first = ordered(cut.first, in: part.before(cut.way)), second = ordered(cut.second, in: part.after(cut.way))
            return cut.way.course == .downThePage && direction == .rightToLeft ? second + first : first + second
        }

        /// What a cut along `way` costs beside one of the other course.
        private func cost(of way: Way) -> Double {
            way.course == .acrossThePage ? way.share - preferenceForTiers : way.share
        }

        /// The balloons `numbers` of one panel: the upper first, and of two
        /// side by side the one on the side the comic is read from.
        private func inOnePanel(_ numbers: [Int]) -> [Int] {
            /// Whether the balloon `one` is read before `other`, the two alone.
            func isRead(_ one: Int, before other: Int) -> Bool {
                guard areSideBySide(one, other) else { return boxes[one].midY < boxes[other].midY }
                return direction == .leftToRight ? boxes[one].midX < boxes[other].midX : boxes[one].midX > boxes[other].midX
            }
            var waiting = numbers.sortedStably { boxes[$0].midY < boxes[$1].midY }
            var ordered: [Int] = []
            while !waiting.isEmpty {
                // The uppermost that no other is read before; the uppermost of all where they go around in a circle.
                let next = waiting.firstIndex { one in !waiting.contains { isRead($0, before: one) } } ?? 0
                ordered.append(waiting.remove(at: next))
            }
            return ordered
        }

        /// Whether two balloons stand at one height: they share half of the
        /// lower one's height, outlines included.
        private func areSideBySide(_ one: Int, _ other: Int) -> Bool {
            let shared = min(outlines[one].maxY, outlines[other].maxY) - max(outlines[one].minY, outlines[other].minY)
            return 2 * shared >= min(outlines[one].height, outlines[other].height)
        }

        // MARK: - Finding a Way

        /// What the ways through a part of the page along one course come to.
        private struct Ways {
            /// The cheapest that parts its balloons, and the balloons above it,
            /// or to its left, and the others.
            var cut: (way: Way, first: [Int], second: [Int])?
            /// The nearest gap before all of its balloons, and after them.
            var before: Way?
            var after: Way?
        }

        /// The ways through `part` along `course`: of those that part the
        /// balloons `numbers` the cheapest, and among several the one that
        /// parts them most evenly.
        private func ways(through part: Part, _ course: Course, between numbers: [Int]) -> Ways {
            let steps = course == .acrossThePage ? part.columns : part.rows
            let places = course == .acrossThePage ? part.rows : part.columns
            var ways = Ways()
            guard steps.count > 1, places.count > 1 else { return ways }
            let (costs, asides) = leastCosts(through: part, course, steps: steps, places: places)

            let whole = Double(drawingCost) * Double(steps.count)
            for end in places.indices {
                let place = end - places.lowerBound, share = Double(costs[place]) / whole
                guard share <= greatestShare, share <= max(ways.cut?.way.share ?? 1, cleanShare) else { continue }
                let way = Way(course: course, places: wayBack(from: place, asides, depth: places.count).map { places.lowerBound + $0 }, share: share)
                /// Whether the balloon `number` is above the way, or to its left.
                func isBefore(_ number: Int) -> Bool {
                    let along = course == .acrossThePage ? boxes[number].midX : boxes[number].midY
                    let across = course == .acrossThePage ? boxes[number].midY : boxes[number].midX
                    return across < CGFloat(way.places[min(max(Int(along) - steps.lowerBound, 0), steps.count - 1)])
                }
                let first = numbers.filter(isBefore), second = numbers.filter { !isBefore($0) }
                if first.isEmpty || second.isEmpty {
                    guard share <= cleanShare else { continue }
                    if first.isEmpty { ways.before = way } else if ways.after == nil { ways.after = way }
                    continue
                }
                // Balloons side by side are on one tier, so that no gap between tiers runs between them.
                if course == .acrossThePage, first.contains(where: { one in second.contains { areSideBySide(one, $0) } }) { continue }
                if let cut = ways.cut {
                    let isMoreEven = min(first.count, second.count) > min(cut.first.count, cut.second.count)
                    guard share < cut.way.share || (share == cut.way.share && isMoreEven) else { continue }
                }
                ways.cut = (way, first, second)
            }
            return ways
        }

        /// The least that a way through `part` along `course` costs to come to
        /// each of `places` at its end, and, for each step and place, whether
        /// it comes there from the place before (-1), the place after (1), or
        /// straight on (0).
        private func leastCosts(
            through part: Part, _ course: Course, steps: Range<Int>, places: Range<Int>
        ) -> (costs: [Int32], asides: [Int8]) {
            let depth = places.count
            var least = [Int32](repeating: 0, count: depth)
            var asides = [Int8](repeating: 0, count: steps.count * depth)
            for (step, along) in steps.enumerated() {
                let before = least
                let inside = course == .acrossThePage ? part.rowsInColumn[along] : part.columnsInRow[along]
                for (place, across) in places.enumerated() {
                    let x = course == .acrossThePage ? along : across, y = course == .acrossThePage ? across : along
                    // Nothing is paid before the way comes into the part, or once it is out at its far end.
                    let isBetweenItsEnds = course == .acrossThePage ? part.columnsInRow[y].contains(x) : part.rowsInColumn[x].contains(y)
                    let cost = !isBetweenItsEnds ? 0 : inside.contains(across) ? costs[y * width + x] : drawingCost
                    let aside = cost == 0 ? 0 : drawingCost
                    var best = before[place]
                    if place > 0, before[place - 1] + aside < best {
                        best = before[place - 1] + aside
                        asides[step * depth + place] = -1
                    }
                    if place + 1 < depth, before[place + 1] + aside < best {
                        best = before[place + 1] + aside
                        asides[step * depth + place] = 1
                    }
                    least[place] = best + cost
                }
            }
            return (least, asides)
        }

        /// The places a way that ends at `place` runs through, from its first
        /// step to its last, as `asides` says for each step of `depth` places.
        private func wayBack(from place: Int, _ asides: [Int8], depth: Int) -> [Int] {
            var place = place
            var way = [Int](repeating: 0, count: asides.count / depth)
            for step in way.indices.reversed() {
                way[step] = place
                place += Int(asides[step * depth + place])
            }
            return way
        }
    }
}
