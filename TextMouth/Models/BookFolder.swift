import Foundation
import TextMouthBase

struct BookFolder: Identifiable, Codable, Hashable, KeepsUnknownKeysBesideSynthesizedCoding {
    private(set) var id: UUID
    var name: String
    var parentPath: String  // empty for root-level folders
    var dateCreated: Date
    /// How listening goes on from one book of the folder to another (FR19),
    /// for the books directly in it. Nil is the standard options, which are
    /// never stored, so a library written before it existed reads as
    /// standard and a folder left as it was saves exactly as it was. It
    /// follows the folder when the folder is renamed or moved, which change
    /// `name` and `parentPath` in place.
    var listeningOptions: ListeningOptions?
    /// The voice, speed, and pitch the folder keeps of its own (FR23), for
    /// the books in it and in the folders inside it that keep none. Nil
    /// while they are switched off, and then not written; it follows the
    /// folder as its listening options do.
    var playbackScope: PlaybackScope?

    init(id: UUID = UUID(), name: String, parentPath: String = "", dateCreated: Date = Date()) {
        self.id = id
        self.name = name
        self.parentPath = parentPath
        self.dateCreated = dateCreated
        self.listeningOptions = nil
        self.playbackScope = nil
    }

    /// The same folder under `id`: a row made again from the folder on disk
    /// takes back the ID its lost row had, which its feed and the sync know
    /// it by (`SyncProjection.restoringArrangement(of:readingList:)`), and a
    /// folder that a sync folded into another device's takes that one's
    /// (`SyncFolderPlan`).
    func withID(_ id: UUID) -> BookFolder {
        var folder = self
        folder.id = id
        return folder
    }

    /// The keys of the folder's entry in library.json that this TextMouth
    /// does not know (V04, `UnknownKeys`), written back as they were; none
    /// in a folder made here. A folder renamed or moved is changed in
    /// place, and keeps them. The synthesized coding passes them over:
    /// `Library` reads and writes them beside the fields
    /// (`WithUnknownKeys`).
    var unknownKeys = UnknownKeys()

    /// Whether `name` is a key of a folder's entry that this version knows
    /// (`KeepsUnknownKeysBesideSynthesizedCoding`).
    static func isCodingKey(_ name: String) -> Bool {
        CodingKeys(stringValue: name) != nil
    }

    /// What a folder's entry holds, for the scan that says whether a file
    /// can hold unknown keys (`StoredKeyScan`). Its listening options and
    /// its playback scope keep their own (`UnreadableFields`), and are not
    /// looked into.
    static let keySchema = StoredKeySchema(isKnown: { BookFolder.isStoredKey($0) })

    var fullPath: String {
        if parentPath.isEmpty {
            return name
        }
        return "\(parentPath)/\(name)"
    }

    var depth: Int {
        if fullPath.isEmpty { return 0 }
        return fullPath.components(separatedBy: "/").count
    }

    static let maxDepth = 4

    /// The names no folder may have: the keys the categories' sort settings
    /// are saved under (`LibraryCategory.sortSettingsKey`), and the former No
    /// Folder category's key, which Unopened still reads.
    static let reservedNames: Set<String> = Set(LibraryCategory.allCases.compactMap(\.sortSettingsKey))
        .union([LibraryCategory.formerNoFolderSortSettingsKey])

    /// Normalize user-entered names without allowing filesystem navigation or
    /// names reserved for packages and the library's category sort settings.
    /// Names are stored in Unicode NFC, so a composed é (U+00E9) and a
    /// decomposed e + U+0301 persist identically; the user's casing is kept.
    static func normalizedName(_ name: String) -> String? {
        let normalized = name.replacingOccurrences(of: "/", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCanonicalMapping
        guard !normalized.isEmpty,
              normalized != ".", normalized != "..",
              !normalized.contains("\0"),
              !normalized.lowercased().hasSuffix(".tmb"),
              !Self.reservedNames.contains(normalized) else {
            return nil
        }
        return normalized
    }

    /// Internal paths are relative folder components, never absolute paths or
    /// paths containing traversal. The empty path denotes the library root.
    /// Swift's `==` treats canonically equivalent strings as equal, so names
    /// stored in decomposed form before names were kept in NFC stay valid.
    static func isValidLibraryPath(_ path: String) -> Bool {
        path.isEmpty || path.components(separatedBy: "/").allSatisfy {
            normalizedName($0) == $0
        }
    }

    /// Whether two names or paths use exactly the same Unicode scalars.
    /// Swift's `==` treats canonically equivalent strings as equal, which
    /// hides a normalization-only change such as a decomposed é becoming
    /// composed; renames and repairs need this exact comparison to see it.
    static func spellingsMatch(_ lhs: String, _ rhs: String) -> Bool {
        lhs.hasSameSpelling(as: rhs)
    }

    /// Whether `typed` can rename a folder presently named `currentName`:
    /// `typed` normalizes to a valid folder name, and neither `typed` itself
    /// nor the normalized name it would be saved as is spelled like
    /// `currentName` (B339).
    ///
    /// Shared by the Mac's `RenameFolderSheet` and the iPhone's
    /// `PhoneFolderSheetModel`: checking `typed` keeps Rename off when the
    /// sheet opens on an older decomposed folder name before anything is
    /// typed, while typing the composed accent enables it; checking the
    /// normalized name keeps trailing spaces and already-composed re-entries
    /// disabled.
    static func canRename(to typed: String, from currentName: String) -> Bool {
        guard let saved = normalizedName(typed) else { return false }
        return !typed.hasSameSpelling(as: currentName) && !saved.hasSameSpelling(as: currentName)
    }
}
