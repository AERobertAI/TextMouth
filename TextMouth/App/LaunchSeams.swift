import Foundation
import TextMouthBase
import TextMouthParsers

/// The app's side of the seams of the modules below it (FR76): each lower
/// module declares a protocol or a hook for what only the app can do, and this
/// installs the app's implementation of each, once, first thing at launch, in
/// both apps (the Mac's `TextMouthApp.init()`, the iPhone's
/// `application(_:didFinishLaunchingWithOptions:)`). Until then each module is
/// safe on its own: the diagnostic log holds its lines, a switch of language
/// only posts its notification, a braille translation fails as a missing
/// helper does, an audio file has no title, artist, or chapter markers, and
/// a textutil conversion fails as one of a file textutil cannot read does.
enum LaunchSeams {
    /// Installs the app's implementation of every seam.
    @MainActor static func install() {
        // The diagnostic log's files, before anything logs; a line logged
        // earlier was held, and is written now.
        DiagnosticLog.install(sink: DiagnosticLogFileSink())
        // The menu bar's observer of the interface language.
        InterfaceLanguage.installObserver()
        // The braille readers' translator: liblouis in the Mac's helper, or
        // in the iPhone app's own process.
        BrailleTranslation.install(BrailleTranslator.ForParsers())
        // The audiobook parser's reader of titles, artists, and chapter
        // markers: AVFoundation as the player opens a file, and FFmpeg.
        AudioFileMetadata.install(AudioPlaybackService.ForParsers())
        // The document reader's textutil, in a child process under the
        // watchdog; on the iPhone, which starts none, every run is refused.
        TextutilConversion.install(TextutilConverter.ForParsers())
    }
}
