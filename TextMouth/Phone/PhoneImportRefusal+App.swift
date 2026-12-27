import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - The App's Half

/// The app's half of `PhoneImportRefusal` (FR76): its sentences, in the
/// phone's words (`PhoneImportWording`), and the refusal of audio no
/// conversion could import, which asks the app's converters. The parsers
/// declare the refusal and its cases, with the braille refusal their reader
/// throws.
extension PhoneImportRefusal: LocalizedError {
    /// The sentence a person hears about the file called `name` (as
    /// `PhoneImportWording.displayName(of:)` gives it), or about "This
    /// file" when `name` is nil.
    func sentence(naming name: String?) -> String {
        switch self {
        case let .undecodedSound(fileName):
            return PhoneImportWording.undecodedSoundRefusal(fileName: fileName)
        case .wordOlderThanSix:
            return PhoneImportWording.wordOlderThanSixRefusal(name)
        case .conflictingWordVersions:
            return PhoneImportWording.conflictingWordVersionsRefusal(name)
        case let .macBrailleTable(table):
            return PhoneImportWording.macBrailleTableRefusal(name, table: table)
        case let .missingTracks(count, first):
            return PhoneImportWording.missingTracks(name, count: count, first: first)
        case .indexFile:
            return PhoneImportWording.indexFileRefusal(name)
        }
    }

    /// The sentence without the file's name, for an alert that has no
    /// `ImportFailure` around the refusal to name the file. `package`, as
    /// `LocalizedError` is public and the refusal is the parsers' `package`
    /// type: Swift asks a conformance written outside the type's module for a
    /// witness as visible as the type (FR76).
    package var errorDescription: String? {
        sentence(naming: nil)
    }

    // MARK: - Audio

    /// Refuse a shortened book before staging. Repeated tracks and web
    /// addresses keep the playlist reader's existing messages.
    static func requireTracks(_ skipped: [M3UPlaylist.Skipped]) throws {
        let missing = skipped.filter { $0.reason == .missing || $0.reason == .outsideFolder }
        if let first = missing.first {
            throw PhoneImportRefusal.missingTracks(count: missing.count, first: PlaylistImportWording.shortened(first.location))
        }
    }

    /// Throws for the files among `sources`, those an import would convert,
    /// that no conversion could import, before any is converted; nothing for
    /// none: a copy-protected Windows Media, Matroska, WebM or RealMedia file, with the
    /// Mac's own refusal (`FFmpegAudioConverter.Failure.copyProtected`,
    /// FU-FFMPEG). No Mac could convert it either, so it is told as such
    /// before any other file's conversion fails.
    ///
    /// Until FMT55 this also refused, naming its kind, every file the Mac
    /// hands to Apple's converter (Ogg, AC-3, AMR, MP2, CAF, and the rest).
    /// The phone now converts those with the FFmpeg in the app
    /// (`ImportAudioConverter.convert`'s iPhone branch), so nothing is
    /// refused for its format here: a file FFmpeg cannot read fails its
    /// conversion as on the Mac, and one whose codec only Apple's converter
    /// decodes is refused there (`undecodedSound`).
    static func refuseConversion(of sources: [URL]) throws {
        if sources.contains(where: { FFmpegAudioConverter.isCopyProtected($0, container: FFmpegContainer.of(fileAt: $0)) }) {
            throw FFmpegAudioConverter.Failure.copyProtected
        }
    }
}
