// RAR reading (FMT58), ported from rardecode v2.4.6 (Nicholas Waples,
// BSD 2-clause; see Licenses/rardecode/LICENSE): volume.go's
// `nextNewVolName`, `nextOldVolName`, `fixFileExtension`, and
// `volumeManager`.

import Foundation
import TextMouthBase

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
    /// like, or ".partN.rar" with N above 1 (`part(in:)`). A set of files
    /// imported together leaves such a file to its first volume.
    package static func isLaterVolume(_ name: String) -> Bool {
        let lowered = name.lowercased()
        let pathExtension = Array((lowered as NSString).pathExtension.utf8)
        if pathExtension.count == 3, (UInt8(ascii: "r")...UInt8(ascii: "z")).contains(pathExtension[0]),
           digits.contains(pathExtension[1]), digits.contains(pathExtension[2]) {
            return true
        }
        return (part(in: name)?.number ?? 0) > 1
    }

    /// The later volumes among `urls` by the first volume they belong to, which lies in the same folder, in their order:
    /// files chosen together are imported one by one, and a set of volumes is one archive, read from its first. A later
    /// volume chosen without its first is in no set, to be refused in words. Only the names say so: the archive itself says which of them it goes on in (`OwnArchive.laterFiles`).
    package static func laterVolumes(amongFiles urls: [URL]) -> [URL: [URL]] {
        // One folder may be spelled in two ways, with and without /private.
        let places = laterVolumes(among: urls.map(\.lastPathComponent), acrossFolders: false) {
            urls[$0].deletingLastPathComponent().resolvingSymlinksInPath().path
        }
        return places.keys.sorted().reduce(into: [:]) { sets, index in
            if let place = places[index] { sets[urls[place.first], default: []].append(urls[index]) }
        }
    }

    /// Those of `files` that are not among `others`, all in one folder. Letter case doesn't tell two names apart: a Mac's
    /// disk finds "Book.part2.rar" where the reader looks for "book.part2.rar".
    package static func files(_ files: [URL], without others: [URL]) -> [URL] {
        let names = Set(others.map { CompanionFiles.caseFolded($0.lastPathComponent) })
        return files.filter { !names.contains(CompanionFiles.caseFolded($0.lastPathComponent)) }
    }

    /// The later volumes among the files `names` that belong to a first volume among them, by index: the first's index,
    /// and the name the reader looks for, which is the volume's own save for letter case. The names are followed as the
    /// reader follows them, past a volume that is missing, so that a set stays one. `folder` gives the folder of a file;
    /// a volume belongs to a first of its own folder. With `acrossFolders`, one from another folder joins too, if it is
    /// the only volume of its name and no other first has that first's name.
    package static func laterVolumes(
        among names: [String], acrossFolders: Bool, folder: (Int) -> String?
    ) -> [Int: (first: Int, name: String)] {
        var later: [String: [Int]] = [:]
        // The sets the later volumes are of. A first of no such set is not followed, however many archives are chosen.
        var sets: Set<String> = []
        for (index, name) in names.enumerated() where isLaterVolume(name) {
            later[CompanionFiles.caseFolded(name), default: []].append(index)
            sets.insert(setName(of: name))
        }
        guard !later.isEmpty else { return [:] }
        let firsts = names.indices.filter { isFirstVolume(names[$0]) && sets.contains(setName(of: names[$0])) }
        let namesakes = Dictionary(grouping: firsts) { CompanionFiles.caseFolded(names[$0]) }
        var places: [Int: (first: Int, name: String)] = [:]
        for first in firsts {
            let parent = folder(first)
            let found = laterVolumes(after: names[first], stoppingAtGap: false) { expected -> Int? in
                let candidates = (later[CompanionFiles.caseFolded(expected)] ?? []).filter { places[$0] == nil }
                if let near = candidates.first(where: { folder($0) == parent }) { return near }
                let isOnlyOne = candidates.count == 1 && namesakes[CompanionFiles.caseFolded(names[first])]?.count == 1
                return acrossFolders && isOnlyOne ? candidates[0] : nil
            }
            for volume in found { places[volume.item] = (first, volume.name) }
        }
        return places
    }

    /// What the names of one set's volumes have in common, case-folded: "book.part.rar" for "Book.part2.rar", and
    /// "book.rar" for "Book.rar" and "Book.r00".
    private static func setName(of name: String) -> String {
        let common = part(in: name).map { $0.before + $0.after } ?? (name as NSString).deletingPathExtension
        return CompanionFiles.caseFolded(common + ".rar")
    }

    /// Whether `name` is a volume of the newer naming, "book.part1.rar" or a later one.
    package static func isPartName(_ name: String) -> Bool {
        part(in: name) != nil
    }

    /// The parts of a ".partN.rar" name: its number, and what stands before and after it, without the extension; nil for
    /// any other name. After the number may stand how many volumes there are, or the mark of a copy, as in
    /// "book.part2of3.rar", "book.part2-1.rar" (a file that iOS received again) and "book.part2 (1).rar": anything without
    /// a dot and with one number at most, since `nextNew` then counts the same number.
    private static func part(in name: String) -> (before: String, number: Int, digits: String, after: String)? {
        let stem = (name as NSString).deletingPathExtension
        guard (name as NSString).pathExtension.lowercased() == "rar",
              let part = stem.range(of: ".part", options: [.backwards, .caseInsensitive]) else { return nil }
        /// Whether `character` is one of the digits `nextNew` counts by.
        func isDigit(_ character: Character) -> Bool { character.isASCII && character.isNumber }
        let number = stem[part.upperBound...].prefix(while: isDigit)
        let after = stem[number.endIndex...]
        guard let value = Int(number), !after.contains("."), after.split(whereSeparator: { !isDigit($0) }).count < 2 else { return nil }
        return (String(stem[..<part.upperBound]), value, String(number), String(after))
    }

    /// Whether `name` is a volume of an archive that starts with a ".rar" file: a ".rar" that is no later volume.
    package static func isFirstVolume(_ name: String) -> Bool {
        (name as NSString).pathExtension.lowercased() == "rar" && !isLaterVolume(name)
    }

    /// The name of the volume after `name` in one naming: "book.part2.rar" by parts, "book.r00" by the older.
    package static func next(after name: String, byParts: Bool) -> String? {
        byParts ? nextNew(after: name) : nextOld(after: name)
    }

    /// The names the first volume of the set of the later volume `later` may have, likeliest first: "book.part01.rar" for
    /// "book.part03.rar", with the number's width kept; for "book.part10.rar" also "book.part1.rar", since some programs
    /// write no zeros; and "book.rar" for "book.r00".
    package static func firstNames(ofSetWith later: String) -> [String] {
        guard let part = part(in: later) else { return [(later as NSString).deletingPathExtension + ".rar"] }
        let padding = String(repeating: "0", count: max(0, part.digits.count - 1))
        return (padding.isEmpty || part.digits.hasPrefix("0") ? [padding] : [padding, ""]).map {
            part.before + $0 + "1" + part.after + "." + (later as NSString).pathExtension
        }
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
    /// The name of the volume that was asked for and that no file had, as far as it is known.
    private var nameNotFound: String?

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
        RARVolumeNames.isLaterVolume(names[0]) ? RARVolumeNames.firstNames(ofSetWith: names[0]).first : nameNotFound
    }

    package func volume(at index: Int, oldNames: Bool) throws -> (any ArchiveVolume)? {
        // Volumes are asked for in order; each name comes from the one before.
        while names.count <= index {
            guard let last = names.last, let next = nextName(after: last, oldNames: oldNames) else { return nil }
            names.append(next)
        }
        let url = directory.appendingPathComponent(names[index])
        guard FileManager.default.fileExists(atPath: url.path) else {
            // No second volume has shown how this set is named, so the first's own name says it.
            nameNotFound = index == 1
                ? RARVolumeNames.next(
                    after: RARVolumeNames.withArchiveExtension(names[0]), byParts: !oldNames && RARVolumeNames.isPartName(names[0]))
                : names[index]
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
