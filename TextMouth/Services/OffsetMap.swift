import Foundation

/// A bidirectional mapping between character offsets in two versions of a text
/// (e.g., before and after a transformation like filtering, insertion, or substitution).
///
/// Each "point" records a position in the target text and the cumulative delta
/// at that position.  To convert target→source: add the delta.
/// To convert source→target: subtract the delta.
///
/// Convention:
///   - "source" = the input text (before transformation)
///   - "target" = the output text (after transformation)
///   - A positive delta means the target is *shorter* (characters were removed)
///   - A negative delta means the target is *longer* (characters were inserted)
struct OffsetMap: Equatable {

    /// A sorted list of (targetPos, cumulativeDelta).
    /// targetPos is the position in the target text where the delta changes.
    /// cumulativeDelta is the total shift at that position.
    /// To recover source position: sourcePos = targetPos + delta
    let points: [(targetPos: Int, cumulativeDelta: Int)]

    /// Whether a place in the source text where something was inserted maps
    /// to the start of what was inserted, rather than to the end: true for
    /// the marks before pictures' descriptions (`PictureNoteMark`), so that
    /// speech started at a description starts with its mark.
    var mapsBeforeInsertions = false
    /// Ordered start/end pairs. Every position inside a pair belongs to its start in both texts.
    var mapsWholeSpans = false

    /// An identity map — no offset changes.
    static let identity = OffsetMap(points: [])

    /// Whether this map has any offset changes.
    var hasChanges: Bool { !points.isEmpty }

    /// Convert a target-text offset to the corresponding source-text offset.
    /// target + delta = source
    func toSource(_ targetOffset: Int) -> Int {
        mapped(targetOffset, fromSource: false)
    }

    /// Convert a source-text offset to the corresponding target-text offset.
    /// target = source - delta  (we search for the right delta by walking source positions)
    func toTarget(_ sourceOffset: Int) -> Int {
        guard !points.isEmpty else { return sourceOffset }
        if mapsWholeSpans { return mapped(sourceOffset, fromSource: true) }
        // `points` are sorted by target position, not by source position.
        // Source-side breakpoints can move backward when mixed insertions
        // and deletions occur, so this path intentionally remains linear
        // to preserve the "last target-sorted point whose source position
        // is <= sourceOffset" semantics (< with `mapsBeforeInsertions`).
        let reached = points.prefix { point in
            let source = point.targetPos + point.cumulativeDelta
            return source < sourceOffset || (source == sourceOffset && !mapsBeforeInsertions)
        }
        return max(0, sourceOffset - (reached.last?.cumulativeDelta ?? 0))
    }

    /// Pin whole spans again after later replacements. A longer final word
    /// could otherwise map past its equation before we undo the substitution.
    /// These stages record nonoverlapping edits in source order.
    func anchors(through ordered: [OffsetMap]) -> Self {
        guard points.count >= 2 else { return OffsetMap(points: [], mapsWholeSpans: true) }
        var edges: [(targetPos: Int, cumulativeDelta: Int)] = []
        edges.reserveCapacity(points.count)
        var previousEnd = 0
        for index in stride(from: 0, to: points.count - 1, by: 2) {
            let start = max(previousEnd, ordered.reduce(points[index].targetPos) { $1.anchoredTarget($0) })
            let end = ordered.reduce(points[index + 1].targetPos) { $1.anchoredTarget($0) }
            guard start < end else { continue }
            edges.append((start, 0))
            edges.append((end, 0))
            previousEnd = end
        }
        return OffsetMap(points: edges, mapsWholeSpans: true)
    }

    /// Map one source position through a stage whose points record
    /// nonoverlapping edits in source order, clamping inside any shrinking
    /// replacement whose only breakpoint sits at its end.
    private func anchoredTarget(_ offset: Int) -> Int {
        var low = 0
        var high = points.count
        while low < high {
            let mid = low + (high - low) / 2
            let point = points[mid]
            let edge = point.targetPos + point.cumulativeDelta
            if edge < offset || (edge == offset && !mapsBeforeInsertions) {
                low = mid + 1
            } else {
                high = mid
            }
        }
        var target = offset
        if low > 0 {
            let point = points[low - 1]
            target = mapsWholeSpans && low % 2 == 1 ? point.targetPos : offset - point.cumulativeDelta
        }
        if low < points.count {
            target = min(target, points[low].targetPos)
        }
        return max(0, target)
    }

    /// Find the last boundary at or before this offset. Whole spans are
    /// ordered in both texts, including a shared end and start.
    private func mapped(_ offset: Int, fromSource: Bool) -> Int {
        var low = 0
        var high = points.count

        while low < high {
            let mid = low + (high - low) / 2
            let point = points[mid]
            let edge = point.targetPos + (fromSource ? point.cumulativeDelta : 0)
            if edge < offset || (edge == offset && !(fromSource && mapsBeforeInsertions)) {
                low = mid + 1
            } else {
                high = mid
            }
        }

        guard low > 0 else { return offset }
        let point = points[low - 1]
        if mapsWholeSpans, low % 2 == 1 {
            return point.targetPos + (fromSource ? 0 : point.cumulativeDelta)
        }
        return fromSource ? offset - point.cumulativeDelta : offset + point.cumulativeDelta
    }

    /// Two maps with the same points can still disagree at an insertion
    /// or inside an equation. Compare both policies as well as the tuples.
    static func == (lhs: OffsetMap, rhs: OffsetMap) -> Bool {
        lhs.mapsWholeSpans == rhs.mapsWholeSpans && lhs.mapsBeforeInsertions == rhs.mapsBeforeInsertions
            && lhs.points.elementsEqual(rhs.points, by: ==)
    }
}


/// Chains multiple `OffsetMap` stages into a single bidirectional mapping.
///
/// Given stages [A, B, C] where:
///   A maps original→filtered, B maps filtered→paused, C maps paused→modified
/// then `toModified(x)` computes C.toTarget(B.toTarget(A.toTarget(x)))
/// and  `toOriginal(x)` computes A.toSource(B.toSource(C.toSource(x)))
struct ComposedOffsetMap: Equatable {
    /// The stages in source→target order.
    let stages: [OffsetMap]

    /// Convert an offset in the original (source-most) text to the final (target-most) text.
    func toModified(_ originalOffset: Int) -> Int {
        stages.reduce(originalOffset) { $1.toTarget($0) }
    }

    /// Convert an offset in the final (target-most) text back to the original (source-most) text.
    func toOriginal(_ modifiedOffset: Int) -> Int {
        stages.reversed().reduce(modifiedOffset) { $1.toSource($0) }
    }

    /// Whether any stage has offset changes.
    var hasChanges: Bool { stages.contains(where: { $0.hasChanges }) }
}
