import Foundation

/// The files a ZIP batch passed over because they are in no format
/// TextMouth imports, counted by extension, so the end of a batch that
/// found no book can say what the archive held instead. Until October 13,
/// 2026 such a batch said only that it found no books, and only to
/// VoiceOver: an archive of 176 Ogg radio dramas, before TextMouth played
/// Ogg, was extracted, searched, and removed without a word on screen.
package struct NonBookFiles: Equatable, Sendable {
    /// How many files have each extension, lowercased, with "" for files
    /// without one.
    package var countsByExtension: [String: Int] = [:]

    /// Makes one from each stored property, as the initializer Swift writes does; written
    /// out so that code outside this module can call it (FR76).
    package init(countsByExtension: [String: Int] = [:]) {
        self.countsByExtension = countsByExtension
    }

    /// How many files there are in all.
    package var total: Int { countsByExtension.values.reduce(0, +) }

    /// Each extension with its count, most files first, and in alphabetical
    /// order among extensions with as many, so a message names the same
    /// kinds in the same order every time.
    package var kinds: [(fileExtension: String, count: Int)] {
        countsByExtension
            .map { (fileExtension: $0.key, count: $0.value) }
            .sortedStably { $0.count != $1.count ? $0.count > $1.count : $0.fileExtension < $1.fileExtension }
    }

    /// Counts the file at `url` by its extension.
    package mutating func add(_ url: URL) {
        countsByExtension[url.pathExtension.lowercased(), default: 0] += 1
    }

    /// Adds `other`'s counts to `files`'.
    package static func += (files: inout NonBookFiles, other: NonBookFiles) {
        files.countsByExtension.merge(other.countsByExtension, uniquingKeysWith: +)
    }
}
