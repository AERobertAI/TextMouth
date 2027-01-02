import Foundation
import TextMouthParsers

// MARK: - Searching One Book

/// Searches a whole book. Synchronous and free of shared state, so it can
/// run off the main actor, and cancellable through `isCancelled`.
package enum BookSearchEngine {
    /// The most matches one search lists. A broader query yields more rows
    /// than anyone would review one at a time; stopping here also bounds the
    /// work, memory, and rows that a query such as "e" would otherwise cost.
    /// The sheet keeps every row it lists alive for VoiceOver (TODO A10),
    /// which costs about half a millisecond and a tenth of a megabyte a row
    /// to draw, so 500 rows draw in about a quarter of a second; 2,000, the
    /// limit until then, took over a second and some 200 megabytes.
    package static let resultLimit = 500

    /// Ignore case and list any sentence at the requested time before
    /// the text matches in reading order.
    /// - Throws: `CancellationError` once `isCancelled` returns true. A
    ///   cancelled search reports nothing, never a partial result.
    package static func search(
        query: String,
        useRegex: Bool,
        in corpus: BookSearchCorpus,
        limit: Int = resultLimit,
        isCancelled: () -> Bool = { Task.isCancelled }
    ) throws -> BookSearchOutcome {
        try search(
            query: query,
            options: TextSearchOptions(matchCase: false, isRegularExpression: useRegex),
            in: corpus,
            limit: limit,
            isCancelled: isCancelled
        )
    }

    /// List the sentence at a typed time first, then text matches in
    /// reading order. Relocating a Search Library match asks for text only.
    /// - Throws: `CancellationError` once `isCancelled` returns true. A
    ///   cancelled search reports nothing, never a partial result.
    package static func search(
        query: String,
        options: TextSearchOptions,
        in corpus: BookSearchCorpus,
        limit: Int = resultLimit,
        includeTimeResult: Bool = true,
        isCancelled: () -> Bool = { Task.isCancelled }
    ) throws -> BookSearchOutcome {
        let matcher: BookTextSearch.Matcher
        do {
            guard let compiled = try BookTextSearch.Matcher(query: query, options: options) else {
                return .matches([], isTruncated: false)
            }
            matcher = compiled
        } catch {
            return .invalidPattern(error.localizedDescription)
        }

        let collected = try collectResults(
            in: corpus.chapterTexts,
            limit: limit,
            isCancelled: isCancelled
        ) { chapterText, visit in
            matcher.enumerateRanges(in: chapterText, shouldStop: isCancelled, visit: visit)
        }

        // A time and a literal match both count toward the same row limit
        // and both get the usual location, spoken time and jump target.
        var results = collected.results
        var truncated = collected.isTruncated
        if includeTimeResult, let found = corpus.timing?.sentence(atTimeIn: query) {
            results.insert(BookSearchResult(
                isTimeMatch: true, chapterIndex: found.chapterIndex, characterOffset: found.characterOffset,
                matchedText: found.text, contextSnippet: found.text, globalOffset: found.globalOffset
            ), at: 0)
            if results.count > limit {
                results.removeLast()
                truncated = true
            }
        }
        let locationTitles = BookSearchEngine.locationTitles(
            of: results.map { (chapterIndex: $0.chapterIndex, characterOffset: $0.characterOffset) },
            headings: corpus.headings,
            chapterTitles: corpus.chapterTitles,
            bookTitle: corpus.bookTitle
        )
        for index in results.indices {
            results[index].locationTitle = locationTitles[index]
            // A transcript's matches also say when they are heard.
            results[index].time = corpus.timing?.time(
                chapterIndex: results[index].chapterIndex,
                characterOffset: results[index].characterOffset
            )
        }
        return .matches(results, isTruncated: truncated)
    }

    /// Name each match's location by the heading containing it, using the
    /// same rule and fallback as the reader header. The sweep restarts if
    /// the first text match comes before the sentence found by time.
    /// Search in Book's sheet, Search Library, and the reader's bookmarks all
    /// name places so, off the main actor or on it.
    package static func locationTitles(
        of matches: [(chapterIndex: Int, characterOffset: Int)],
        headings: [Heading],
        chapterTitles: [String],
        bookTitle: String
    ) -> [String?] {
        var sweep = HeadingSweep(headings: headings)
        return matches.map { match in
            let contentTitle = chapterTitles.indices.contains(match.chapterIndex)
                ? chapterTitles[match.chapterIndex]
                : nil
            return sweep.position(chapterIndex: match.chapterIndex, characterOffset: match.characterOffset)
                .title(contentTitle: contentTitle, bookTitle: bookTitle)
        }
    }

    /// Turn each chapter's matches into results, in reading order, keeping
    /// at most `limit` of them. `enumerateMatches` reports one chapter's
    /// match ranges to a visitor that returns false once it wants no more.
    /// Kept apart from `search` so tests can count the chapters visited.
    /// - Throws: `CancellationError` once `isCancelled` returns true, checked
    ///   before each chapter and after the last one.
    package static func collectResults(
        in chapterTexts: [String],
        limit: Int,
        isCancelled: () -> Bool,
        enumerateMatches: (_ chapterText: String, _ visit: (NSRange) -> Bool) -> Void
    ) throws -> (results: [BookSearchResult], isTruncated: Bool) {
        var results: [BookSearchResult] = []
        var isTruncated = false
        // UTF-16 offset where the current chapter starts within the book.
        var chapterStart = 0

        for (chapterIndex, chapterText) in chapterTexts.enumerated() {
            if isCancelled() { throw CancellationError() }

            enumerateMatches(chapterText) { match in
                // A range with no String equivalent is skipped, exactly as
                // before, and never counts toward the limit.
                guard let matchRange = Range(match, in: chapterText) else { return true }
                // Finding one more result than the limit is what proves the
                // list is truncated; nothing further needs to be found.
                guard results.count < limit else {
                    isTruncated = true
                    return false
                }
                results.append(BookSearchResult(
                    chapterIndex: chapterIndex,
                    characterOffset: match.location,
                    matchedText: BookTextSearch.keptText(of: chapterText[matchRange]),
                    contextSnippet: BookTextSearch.contextSnippet(in: chapterText, around: matchRange),
                    globalOffset: chapterStart + match.location
                ))
                return true
            }

            if isTruncated { break }
            chapterStart += chapterText.utf16Length
        }

        // Cancellation may have cut the final chapter's scan short; what it
        // found must not be reported as the complete answer.
        if isCancelled() { throw CancellationError() }
        return (results, isTruncated)
    }
}
