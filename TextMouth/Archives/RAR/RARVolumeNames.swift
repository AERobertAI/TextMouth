// RAR reading (FMT58), ported from rardecode v2.4.6 (Nicholas Waples,
// BSD 2-clause; see Licenses/rardecode/LICENSE): volume.go's
// `nextNewVolName`, `nextOldVolName`, `fixFileExtension`, and
// `volumeManager`.

import Foundation

/// How the volumes of a multi-volume archive are named.
package enum RARVolumeNames {
    /// The ASCII digits.
    private static let digits = UInt8(ascii: "0")...UInt8(ascii: "9")

    /// The name of the volume after `name` in the naming RAR 3 brought in,
    /// "book.part1.rar" to "book.part2.rar" (rardecode's `nextNewVolName`):
    /// the volume's number is the last run of digits, or the run before it
    /// in a name like "book.part1of3.rar", and keeps its width. Nil for a
    /// name with no digits.
    package static func nextNew(after name: String) -> String? {
        let bytes = Array(name.utf8)
        // Every run of digits, as a range of the bytes.
        var runs: [Range<Int>] = []
        var index = 0
        while index < bytes.count {
            guard digits.contains(bytes[index]) else {
                index += 1
                continue
            }
            let start = index
            while index < bytes.count, digits.contains(bytes[index]) { index += 1 }
            runs.append(start..<index)
        }
        guard var number = runs.last else { return nil }
        if runs.count >= 2 {
            // "part1of3": the two runs have no dot between them, and a dot
            // stands before the first.
            let before = runs[runs.count - 2]
            let dot = UInt8(ascii: ".")
            if !bytes[before.upperBound..<number.lowerBound].contains(dot), bytes[..<before.lowerBound].contains(dot) {
                number = before
            }
        }
        // A number too long to count starts again at 0, as rardecode's does.
        let next = Int(String(decoding: bytes[number], as: UTF8.self)).map { $0 &+ 1 } ?? 0
        let digitsOfNext = String(max(next, 0))
        let padding = String(repeating: "0", count: max(0, number.count - digitsOfNext.count))
        return String(decoding: bytes[..<number.lowerBound], as: UTF8.self) + padding + digitsOfNext
            + String(decoding: bytes[number.upperBound...], as: UTF8.self)
    }

    /// The name of the volume after `name` in the older naming, "book.rar"
    /// to "book.r00" to "book.r01" (rardecode's `nextOldVolName`); after
    /// ".r99" comes ".s00". Nil for a name with no extension.
    package static func nextOld(after name: String) -> String? {
        var bytes = Array(name.utf8)
        guard let dot = bytes.lastIndex(of: UInt8(ascii: ".")), dot + 1 < bytes.count else { return nil }
        let first = dot + 1
        // An extension that is not a letter and two digits starts the count.
        guard bytes.count - first >= 3, digits.contains(bytes[first + 1]), digits.contains(bytes[first + 2]) else {
            return String(decoding: bytes[...first], as: UTF8.self) + "00"
        }
        // Add one to the two digits; past 99, the letter moves on.
        for place in stride(from: first + 2, through: first, by: -1) {
            if bytes[place] != UInt8(ascii: "9") {
                bytes[place] &+= 1
                break
            }
            bytes[place] = place == first ? UInt8(ascii: "A") : UInt8(ascii: "0")
        }
        return String(decoding: bytes[..<(first + 3)], as: UTF8.self)
    }

    /// `name` with the extension a first volume is counted from (rardecode's
    /// `fixFileExtension`): ".rar" in place of none, or of a self-extracting
    /// archive's ".exe" or ".sfx".
    package static func withArchiveExtension(_ name: String) -> String {
        let base = (name as NSString).deletingPathExtension
        let pathExtension = (name as NSString).pathExtension.lowercased()
        return ["", "exe", "sfx"].contains(pathExtension) ? base + ".rar" : name
    }

    /// Whether `name` is plainly a volume after the first: ".r00" and the
    /// like, or ".partN.rar" with N above 1. A set of files imported
    /// together leaves such a file to its first volume.
    package static func isLaterVolume(_ name: String) -> Bool {
        let lowered = name.lowercased()
        let pathExtension = Array((lowered as NSString).pathExtension.utf8)
        if pathExtension.count == 3, (UInt8(ascii: "r")...UInt8(ascii: "z")).contains(pathExtension[0]),
           digits.contains(pathExtension[1]), digits.contains(pathExtension[2]) {
            return true
        }
        guard pathExtension == Array("rar".utf8) else { return false }
        let stem = (lowered as NSString).deletingPathExtension
        guard let part = stem.range(of: ".part", options: .backwards),
              let number = Int(stem[part.upperBound...]) else { return false }
        return number > 1
    }

    /// `urls` without the later volumes of an archive whose first volume is
    /// among them, in the same folder: files chosen together are imported
    /// one by one, and a set of volumes is one archive, read from its first.
    /// A later volume chosen without its first stays, to be refused in words.
    package static func droppingLaterVolumes(_ urls: [URL]) -> [URL] {
        urls.filter { url in
            let name = url.lastPathComponent.lowercased()
            guard isLaterVolume(name) else { return true }
            // What the first volume's name starts with: "book." for
            // "book.part2.rar" and for "book.r00".
            let stem = (name as NSString).deletingPathExtension
            let prefix = (stem.range(of: ".part", options: .backwards).map { String(stem[..<$0.lowerBound]) } ?? stem) + "."
            return !urls.contains { other in
                let otherName = other.lastPathComponent.lowercased()
                return other.deletingLastPathComponent() == url.deletingLastPathComponent()
                    && !isLaterVolume(otherName) && otherName.hasPrefix(prefix)
                    && ["rar", "exe", "sfx", "cbr"].contains((otherName as NSString).pathExtension)
            }
        }
    }

    /// Whether `name` is a volume of the newer naming, "book.part1.rar" or a later one.
    package static func isPartName(_ name: String) -> Bool {
        partNumber(of: name) != nil
    }

    /// The number of a ".partN.rar" name; nil for any other name.
    private static func partNumber(of name: String) -> Int? {
        let lowered = name.lowercased() as NSString
        guard lowered.pathExtension == "rar" else { return nil }
        let stem = lowered.deletingPathExtension
        guard let part = stem.range(of: ".part", options: .backwards) else { return nil }
        return Int(stem[part.upperBound...])
    }

    /// Whether `name` is a volume of an archive that starts with a ".rar" file: a ".rar" that is no later volume.
    package static func isFirstVolume(_ name: String) -> Bool {
        (name as NSString).pathExtension.lowercased() == "rar" && !isLaterVolume(name)
    }

    /// The name of the volume after `name` in one naming: "book.part2.rar" by parts, "book.r00" by the older.
    package static func next(after name: String, byParts: Bool) -> String? {
        byParts ? nextNew(after: name) : nextOld(after: name)
    }

    /// The name of the first volume of the set the later volume `later` belongs to: "book.part1.rar" for
    /// "book.part3.rar", with the number's width kept, and "book.rar" for "book.r00".
    package static func firstName(ofSetWith later: String) -> String {
        let stem = (later as NSString).deletingPathExtension
        guard partNumber(of: later) != nil, let part = stem.range(of: ".part", options: [.backwards, .caseInsensitive]) else {
            return stem + ".rar"
        }
        let width = stem[part.upperBound...].count
        let one = String(repeating: "0", count: max(0, width - 1)) + "1"
        return String(stem[..<part.upperBound]) + one + "." + (later as NSString).pathExtension
    }

    /// The most names followed past a first volume, more than any archive here holds (`ArchiveReaderLimits.volumes`
    /// refuses long before): a set with a volume missing is followed no further than this.
    private static let longestSet = 1_000

    /// The later volumes of the set that starts with `first`, each with the name a reader looks for, in order. `find`
    /// gives what is kept under a name, or nil. With `stoppingAtGap`, the walk ends at the first name with nothing;
    /// without, it goes past it, so that a set with a volume missing is still taken as one.
    package static func laterVolumes<Item>(
        after first: String, stoppingAtGap: Bool, find: (_ expected: String) -> Item?
    ) -> [(name: String, item: Item)] {
        let byParts = isPartName(first)
        var found: [(name: String, item: Item)] = []
        var name = first
        for _ in 0..<longestSet {
            guard let expected = next(after: name, byParts: byParts) else { break }
            name = expected
            if let item = find(expected) {
                found.append((expected, item))
            } else if stoppingAtGap {
                break
            }
        }
        return found
    }
}

/// The volumes of an archive kept as files beside each other: the first is
/// the file given, and each one after it is looked for under the name that
/// follows (rardecode's `volumeManager`).
package final class RARFileVolumes: RARVolumeProvider {
    /// The folder the volumes lie in.
    private let directory: URL
    /// The names of the volumes found so far, in order.
    private var names: [String]
    /// Whether the volumes follow the older naming; nil until the second
    /// volume shows which.
    private var usesOldNames: Bool?
    /// The last volume found, by its index, when a later one was asked for and no file had its name.
    private var lastFoundBeforeMiss: Int?

    /// The volumes that start with the file at `first`.
    package init(first: URL) {
        directory = first.deletingLastPathComponent()
        names = [first.lastPathComponent]
    }

    /// The files of the volumes opened so far.
    package var urls: [URL] { names.map { directory.appendingPathComponent($0) } }

    /// The name of the volume that is missing, as far as the names tell, after opening found one missing: the first
    /// volume's when the file given is a later one, else the one that follows the last found. Nil when no name is
    /// known to be missing, as of volumes renamed by hand.
    package var missingName: String? {
        let first = names[0]
        if RARVolumeNames.isLaterVolume(first) { return RARVolumeNames.firstName(ofSetWith: first) }
        guard let last = lastFoundBeforeMiss else { return nil }
        return RARVolumeNames.next(after: names[last], byParts: RARVolumeNames.isPartName(first))
    }

    package func volume(at index: Int, oldNames: Bool) throws -> (any ArchiveVolume)? {
        // Volumes are asked for in order; each name comes from the one before.
        while names.count <= index {
            guard let last = names.last, let next = nextName(after: last, oldNames: oldNames) else { return nil }
            names.append(next)
        }
        let url = directory.appendingPathComponent(names[index])
        guard FileManager.default.fileExists(atPath: url.path) else {
            lastFoundBeforeMiss = max(index - 1, 0)
            return nil
        }
        return try ArchiveFileVolume(url: url)
    }

    /// The name of the volume after `name`. After the first volume, the
    /// newer naming is tried first unless the archive says it uses the
    /// older, and the older when no file has the newer name.
    private func nextName(after name: String, oldNames: Bool) -> String? {
        if let usesOldNames {
            return usesOldNames ? RARVolumeNames.nextOld(after: name) : RARVolumeNames.nextNew(after: name)
        }
        let first = RARVolumeNames.withArchiveExtension(name)
        if !oldNames, let new = RARVolumeNames.nextNew(after: first),
           FileManager.default.fileExists(atPath: directory.appendingPathComponent(new).path) {
            usesOldNames = false
            return new
        }
        usesOldNames = true
        return RARVolumeNames.nextOld(after: first)
    }
}
