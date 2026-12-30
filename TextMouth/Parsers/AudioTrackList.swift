import Foundation
import TextMouthBase

/// The optional track list beside an archive's recordings (FR59). Each
/// row names a file the import already found. No cell is opened as a path.
/// A missing or ambiguous list leaves the audiobook in its usual order.
package enum AudioTrackList {
    /// A track list is optional and can itself be a compressed workbook.
    /// Bound the input, each expanded part and the cells across all sheets.
    private static let byteLimit: Int64 = 4 * 1024 * 1024

    /// Read the sheet at `url`. Both its `name` and `tracks` are paths
    /// from the root of the archive. The manifest may go one folder down.
    /// Return nil on a damaged, locked, oversized or ambiguous sheet.
    /// Only Cancel stops the import.
    package static func manifest(
        at url: URL, named name: String, tracks: [String], relativeTo location: AudioManifestLocation? = nil
    ) throws -> AudioManifest? {
        try ImportCancellation.throwIfCancelled()
        return try ImportCancellation.attempt {
            try DocumentByteLimit.$current.withValue(min(byteLimit, DocumentByteLimit.current)) {
                var list = ListReader(files: Files(sheet: name, tracks: tracks, location: location))
                let writer = SheetBookWriter { sheet, cells in
                    try list.accept(cells, on: sheet)
                }
                switch BookFormat.format(forExtension: url.pathExtension.lowercased()) {
                case .csv:
                    let bytes = try DocumentByteLimit.contents(of: url)
                    let decoded = try TextFileDecoder.decode(bytes, fileName: url.lastPathComponent, format: .csv, policy: .guess)
                    try DelimitedTextReader.write(text: decoded.text, fileExtension: url.pathExtension, into: writer)
                case .spreadsheet:
                    try SpreadsheetReader.write(url, into: writer)
                default:
                    return nil
                }
                try ImportCancellation.throwIfCancelled()
                guard !writer.cutShort, writer.wantsMoreSheets else { return nil }
                return list.manifest
            }
        }
    }

    /// A reason to decline the whole list, never an import error.
    private enum Unclear: Error {
        case columns, competingSheets, file, order
    }

    // MARK: - Files

    /// Index the real names once. A short name can stand for a path only
    /// when the file is unique. A case collision is ambiguous too.
    private struct Files {
        let location: AudioManifestLocation?
        let prefixes: Set<String>
        let paths: [String: [String]]
        let names: [String: [String]]

        /// Look from the sheet, the archive and a Finder wrapper, often
        /// the same place. Keep the spelling on disk for the manifest.
        init(sheet: String, tracks: [String], location: AudioManifestLocation?) {
            self.location = location
            let directory = (sheet as NSString).deletingLastPathComponent.lowercased()
            prefixes = ["", directory.isEmpty ? "" : directory + "/", location?.prefix.lowercased() ?? ""]
            paths = Dictionary(grouping: tracks) { $0.lowercased() }
            names = Dictionary(grouping: tracks) { ($0 as NSString).lastPathComponent.lowercased() }
        }

        /// Require one matching path, falling back to a unique bare name.
        /// Never interpret a URL, an absolute path or a parent step.
        func track(named cell: String) -> String? {
            let spelling = cell.lowercased()
            let path = spelling.replacingOccurrences(of: "\\", with: "/")
            guard !path.hasPrefix("/"), !path.hasSuffix("/"), !path.hasSuffix("/."), !path.contains(":") else { return nil }
            let parts = path.split(separator: "/").filter { $0 != "." }
            guard !parts.isEmpty, !parts.contains("..") else { return nil }
            let key = parts.joined(separator: "/")
            var matches = prefixes.compactMap { paths[$0 + key] }
            // A backslash can be a Windows separator or a literal part of
            // an archived name. Both spellings must not select recordings.
            if spelling != path { matches += prefixes.compactMap { paths[$0 + spelling] } }
            guard matches.count <= 1 else { return nil }
            // "./01.wav" names a location. Only "01.wav" can stand for
            // the sole track with that name elsewhere in the archive.
            let candidates = matches.first ?? (path.contains("/") ? nil : names[key])
            guard let candidates, candidates.count == 1, let path = candidates.first else { return nil }
            return location?.name(ofTrackAt: path) ?? path
        }
    }

    // MARK: - Columns

    /// Column names belong to the file format, independent of the interface
    /// language. Ignore unrelated columns, tolerate spaces and underscores.
    private enum Column: Hashable {
        case file, title, order, chapter, group, book, author, track

        /// Recognize common export headings, including File Name and Track #.
        init?(_ heading: String) {
            let key = heading.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "#" }
            switch key {
            case "file", "filename", "path", "filepath", "audiofile", "audiofilename", "audiofilepath",
                 "trackfile", "trackfilename": self = .file
            case "title", "tracktitle", "trackname", "chaptertitle", "chaptername", "name": self = .title
            case "order", "position", "number", "trackorder", "tracknumber", "trackno", "track#", "#": self = .order
            case "chapter": self = .chapter
            case "group", "heading", "part", "section": self = .group
            case "book", "booktitle", "album", "albumtitle": self = .book
            case "author", "bookauthor", "artist", "albumartist": self = .author
            case "track": self = .track
            default: return nil
            }
        }

        /// A Track column can name the files, or number them beside a File
        /// column. A Chapter names a track unless Title already does, in
        /// which case it groups consecutive tracks under one heading.
        static func columns(in cells: [String]) throws -> [Column: Int]? {
            let headings = cells.map(Column.init)
            let hasFile = headings.contains(.file)
            let hasTitle = headings.contains(.title)
            guard hasFile || headings.contains(.track) else { return nil }
            var columns: [Column: Int] = [:]
            for (index, heading) in headings.enumerated() {
                guard var key = heading else { continue }
                if key == .track { key = hasFile ? .order : .file }
                if key == .chapter { key = hasTitle ? .group : .title }
                guard columns.updateValue(index, forKey: key) == nil else { throw Unclear.columns }
            }
            return columns
        }
    }

    // MARK: - Rows

    /// The fields needed after the list is put in playing order.
    private struct Row {
        let order: Int
        let file: String
        let title: String?
        let group: String?
    }

    /// Only one visible sheet may give the track list. Keep its matched
    /// tracks and the distinct book details, never an entire workbook.
    private struct ListReader {
        let files: Files
        var sheet = 0
        var sheetWithTracks: Int?
        var columns: [Column: Int]?
        var width = 0
        var rows: [Row] = []
        var seen = Set<String>()
        var orders = Set<Int>()
        var titles = Set<String>()
        var authors = Set<String>()

        /// Read the first nonblank row of each sheet as its column names.
        /// A column of file names alone also gives an explicit playing order.
        mutating func accept(_ cells: [String], on nextSheet: Int) throws {
            if sheet != nextSheet {
                sheet = nextSheet
                let header = try Column.columns(in: cells)
                let bareFile = cells.count == 1 && cells.first.flatMap(files.track(named:)) != nil
                columns = header ?? (bareFile ? [.file: 0] : nil)
                width = cells.count
                if !bareFile { return }
            }
            guard let columns else { return }
            // A header alone is no competing list, whether a blank
            // template comes before the filled sheet or after it.
            if let sheetWithTracks, sheetWithTracks != sheet { throw Unclear.competingSheets }
            sheetWithTracks = sheet
            // An extra field can be a comma missing its quotes. A bare
            // column of names must stay a single column all the way down.
            guard cells.count <= width else { throw Unclear.columns }

            /// Empty or absent cells supply no metadata. Only the path
            /// keeps repeated spaces. A title is read as one line.
            func value(_ column: Column) -> String? {
                guard let index = columns[column], cells.indices.contains(index) else { return nil }
                let cell = cells[index]
                return (column == .file ? cell : SheetBookWriter.singleLine(cell)).nonBlank
            }

            guard let name = value(.file), let file = files.track(named: name), seen.insert(file).inserted else {
                throw Unclear.file
            }
            let order: Int
            if columns[.order] != nil {
                // A numeric cell may have Arabic or Persian digits. The
                // Order column still requires an ungrouped whole number.
                guard let orderText = value(.order),
                      let number = Int(orderText) ?? Int(InterfaceLanguage.decimalInput(orderText)),
                      number >= 0, orders.insert(number).inserted else {
                    throw Unclear.order
                }
                order = number
            } else {
                order = rows.count
            }
            rows.append(Row(order: order, file: file, title: value(.title), group: value(.group)))
            if let title = value(.book) { titles.insert(title) }
            if let author = value(.author) { authors.insert(author) }
        }

        /// A book can take only one title and author. Without agreement,
        /// leave each disputed field to the usual archive import. An
        /// unlisted file still plays after the listed ones (`AudioTrackPlan`).
        var manifest: AudioManifest? {
            guard !rows.isEmpty else { return nil }
            var entries: [AudioManifestEntry] = []
            var group: String?
            for row in rows.sortedStably(by: { $0.order < $1.order }) {
                if let heading = row.group, heading != group {
                    entries.append(.heading(heading))
                    group = heading
                }
                entries.append(.track(AudioManifestTrack(file: row.file, title: row.title)))
            }
            // The archive used to play straight through. A generated
            // manifest must not introduce the default quarter-second gaps.
            return AudioManifest(
                title: titles.count == 1 ? titles.first : nil,
                author: authors.count == 1 ? authors.first : nil,
                pauseBetweenTracksMs: 0, tracks: entries
            )
        }
    }
}
