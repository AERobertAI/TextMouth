import Darwin
import Foundation
import os
import TextMouthBase

/// Whether a file holds audio of the Xiph.Org Foundation's that no Apple
/// framework may open in TextMouth: Ogg, Opus, or Vorbis (B06). Apple's
/// Vorbis decoder once grew TextMouth to 34 GB and took the Mac down, so such
/// audio is converted by another program, or by the iPhone's FFmpeg, and only
/// the result is ever played.
///
/// The file is told by its own bytes, whatever it is named: Ogg, a CAF file,
/// or any sound track of an MPEG-4 or QuickTime file (B88). So is a container
/// that only FFmpeg reads, such as WebM, whose sound is often Opus or Vorbis:
/// Apple's frameworks could play none of them (FU69).
package enum XiphAudio {
    /// What was found in each file asked about since TextMouth opened, by the
    /// file's identity, so that one is read again only after it changes.
    private static let answers = OSAllocatedUnfairLock(initialState: [[Int]: Bool]())
    /// The most answers kept. Past it they are all let go, and each file is
    /// read once more.
    private static let mostAnswers = 10_000

    /// Whether the file at `url` holds such audio, as `holds(_:)` says of its
    /// bytes. Nil while they can't be read, so that it may hold anything: the
    /// file is only in the cloud, and is never downloaded for the question,
    /// or it can't be opened or read to the place asked for. It is looked
    /// into again then. False for anything that is not a regular file.
    /// - Parameters:
    ///   - isDataless: Whether a file is only in the cloud.
    ///   - look: What looks into a file not asked about before; a test counts
    ///     its calls.
    package static func isIn(
        _ url: URL,
        isDataless: (URL) -> Bool = DatalessFiles.isDataless,
        look: (OwnAudioBytes) -> Bool = holds
    ) -> Bool? {
        guard !isDataless(url) else { return nil }
        guard let file = OwnAudioBytes(path: url.path) else {
            var status = stat()
            return stat(url.path, &status) == 0 && status.st_mode & S_IFMT == S_IFREG ? nil : false
        }
        let identity = file.identity
        if let answer = answers.withLock({ $0[identity] }) { return answer }
        let answer = look(file)
        guard !file.readFailed else { return nil }
        answers.withLock { answers in
            if answers.count >= mostAnswers { answers.removeAll() }
            answers[identity] = answer
        }
        return answer
    }

    /// Whether `file` holds such audio, or is an MPEG-4 or CAF file whose
    /// sound can't be told (`MPEG4SoundTracks.mustNotReachApple`). It reads a
    /// few box headers of an MPEG-4 file and a few dozen bytes of any other.
    package static func holds(_ file: OwnAudioBytes) -> Bool {
        guard let head = head(of: file) else { return true }
        if FFmpegContainer.of(head) != nil { return true }
        switch AudioContentSniffer.kind(of: head) {
        case .caf:
            // A CAF file names its codec at the end of the fixed fields of its
            // first chunk, which must be `desc`: the file's header takes 8
            // bytes, the chunk's 12, and the sample rate 8.
            return !head.dropFirst(8).starts(with: Array("desc".utf8))
                || ["opus", "vorb"].contains { head.dropFirst(28).elementsEqual($0.utf8) }
        case .wave, .aiff, .aifc, .au, .wave64:
            // No MPEG-4 file starts so, and hours of plain samples could read
            // as more little boxes than a reading looks at.
            return false
        default:
            return MPEG4SoundTracks(file)?.mustNotReachApple ?? false
        }
    }

    /// The most ID3v2 tags in a row that are looked past.
    private static let mostLeadingTags = 100

    /// The first bytes of the audio of `file`, past any ID3v2 tags before it,
    /// where AVFoundation looks for it: measured on December 21, 2026 with
    /// WAVE, AIFF, and FLAC files, it steps over every tag in a row and takes
    /// no footer for a part of one, and opens no MPEG-4 or CAF file so. Nil
    /// when there are more than `mostLeadingTags`.
    private static func head(of file: OwnAudioBytes) -> [UInt8]? {
        var start = 0
        for _ in 0...mostLeadingTags {
            let head = file.readUpTo(at: start, count: 32)
            let tag = OwnAudioLeadingTag.id3v2Length(in: head, countsFooter: false)
            guard tag > 0 else { return head }
            start += tag
        }
        return nil
    }
}
