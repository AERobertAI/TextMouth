import Foundation
import TextMouthBase

/// Keep a manifest's pauses separately so an edit can be detected even
/// when a longer pause in Settings currently takes precedence.
///
/// Two values are equal when they give the same pause after every chapter,
/// whatever list made them: a list that ends in chapters with no pause is the
/// same value as the list without those entries.
package struct ChapterPauses: Equatable, Sendable {
    /// The seconds of silence after each chapter, by the chapter's index.
    private let seconds: [TimeInterval]

    /// No pause after any chapter: the book plays straight on from each
    /// chapter into the next, as every book did before pauses existed. Equal
    /// to every list of zeros, such as the one a manifest with no pause gives.
    package static let none = ChapterPauses(afterEachChapter: [])

    /// Pauses of `seconds` after the chapters, the first after the first
    /// chapter; a chapter past the list has none. A pause below 0, or not a
    /// number, is none. Trailing entries of no pause are dropped, so the
    /// stored list is the shortest one that gives these pauses, which is what
    /// makes the synthesized `==` compare what the pauses mean.
    package init(afterEachChapter seconds: [TimeInterval]) {
        var cleaned = seconds.map { $0.isFinite ? max(0, $0) : 0 }
        // A chapter past the end of the list has no pause, so a trailing 0 adds nothing.
        while cleaned.last == 0 { cleaned.removeLast() }
        self.seconds = cleaned
    }

    /// The seconds of silence after chapter `chapterIndex`; 0 for a chapter
    /// with none.
    package func after(chapter chapterIndex: Int) -> TimeInterval {
        seconds.indices.contains(chapterIndex) ? seconds[chapterIndex] : 0
    }

    /// One real-time wait. A heading inside a text chapter has no track before it.
    package func pause(afterChapter chapter: Int?, headingPause: TimeInterval) -> TimeInterval {
        max(chapter.map(after(chapter:)) ?? 0, headingPause)
    }

    /// A part, chapter and section with no body between them need just one
    /// pause. Compare the previous heading's span with its title, ignoring
    /// line breaks and any chapters the voice passed over without speaking.
    package static func beginsGroup(
        at index: Int, among headings: [Heading], in content: DocumentContent,
        skipping skipped: Set<String> = [], silentChapters: Range<Int> = 0..<0
    ) -> Bool {
        guard headings.indices.contains(index), !skipped.contains(headings[index].id) else { return false }
        /// Only the final entry at a shared offset has a section of its own.
        func empty(at i: Int) -> Bool {
            i + 1 < headings.count && headings[i].chapterIndex == headings[i + 1].chapterIndex
                && headings[i].characterOffset == headings[i + 1].characterOffset
        }
        guard !empty(at: index) else { return false }
        // A skip ends with its chapter. A later chapter can have body
        // text before its first heading, or no headings at all.
        for k in (0..<index).reversed() where !empty(at: k) {
            let previous = headings[k], next = headings[k + 1]
            guard previous.chapterIndex <= next.chapterIndex, content.chapters.indices.contains(previous.chapterIndex),
                  content.chapters.indices.contains(next.chapterIndex) else { return false }
            let skip = skipped.contains(previous.id) || silentChapters.contains(previous.chapterIndex)
            for i in previous.chapterIndex...next.chapterIndex where !silentChapters.contains(i) {
                if skip && i == previous.chapterIndex { continue }
                let text = content.chapters[i].text
                let start = i == previous.chapterIndex ? text.index(atUTF16Offset: previous.characterOffset) : text.startIndex
                let end = i == next.chapterIndex ? text.index(atUTF16Offset: next.characterOffset) : text.endIndex
                guard start < end else { continue }
                let words = text[start..<end].lazy.filter { !$0.isWhitespace }
                let title = i == previous.chapterIndex ? previous.text : ""
                if !words.isEmpty && !words.elementsEqual(title.lazy.filter { !$0.isWhitespace }) { return true }
            }
            if !skip { return false }
        }
        return true
    }
}
