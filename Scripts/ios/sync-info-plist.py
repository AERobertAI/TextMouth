#!/usr/bin/env python3
"""sync-info-plist.py: writes the iOS app's Info.plist from the Mac app's.

Until now the iOS app used the Mac's plist as it stood: XcodeGen sets
INFOPLIST_FILE to the first Info.plist it finds among a target's sources, even
one the target excludes, so the iOS configurations of the project said
`INFOPLIST_FILE = TextMouth/Resources/Info.plist`. That was by accident, and it
offered "Open in TextMouth" for books the iOS app cannot import, and carried
keys that mean nothing there. The iOS plist is now a file of its own
(TextMouth/Platform/iOS/Info.plist, named by INFOPLIST_FILE in project.yml),
which Xcode merges into the plist it generates (GENERATE_INFOPLIST_FILE). It is
the Mac's plist, so the two cannot drift apart by hand, less what iOS refuses
or has no use for, and with what only iOS needs. This script writes it.

What iOS leaves out, and why. iOS goes by the types a document type names
(`LSItemContentTypes`) and the extensions that the declarations of those types
tag (`UTImportedTypeDeclarations`), not by `CFBundleTypeExtensions`, so a type
is left out by name, with the declaration of any type nothing else names:
- (Until December 12, 2026, also "Ogg Audio" and "Audio Converted at Import",
  which the Mac converts with Apple's afconvert program (ImportAudioConverter),
  and "ALAC Audio", whose one type, `com.apple.coreaudio-format`, is the
  system's type for `.caf` files too, converted the same way; iOS lets an app
  start no program. Since FMT55 the iPhone converts that audio with the FFmpeg
  session in the app itself, so the three are offered as on the Mac.)
- (Until November 17, 2026, also "Audio and Video Converted with ffmpeg"
  (WMA, WebM, Matroska, AVI, and the rest of FFmpegAudioConverter), which the
  Mac converts with the FFmpeg helper it carries. Since FMT54 the iPhone runs
  the same FFmpeg session in the app itself, so they are offered as on the
  Mac, with the declarations of their own types.)
- (Until November 18, 2026, also "Lossless Audio Read by TextMouth" (True
  Audio, WavPack, and Monkey's Audio, with their type declarations):
  TextMouth's own readers decode them inside the app, so nothing stopped the
  iPhone but its import's refusal of every converted format. Since that refusal
  lets them by, they are offered as on the Mac.)
- (The iPhone now offers a BARD package too, so the import can explain
  how to bring its volumes with it.)
- (Until November 16, 2026, also "BRF Braille File", "BRL Braille File", and
  "PEF Braille File", which the Mac's braille helper program reads. Since DR34
  the iPhone translates braille in the app itself, so they are offered as on
  the Mac, with their type declarations.)
- The keys `LSMinimumSystemVersion` and `NSAppleEventsUsageDescription`, which
  are macOS's.

What iOS adds:
- The keys only iOS has (`IOS_ONLY_KEYS`): the audio background mode, without
  which every book stops as the screen locks, the fetch background mode, which
  the feeds' refresh in the background needs, the identifiers of a spoken audio
  export's continued processing task (a wildcard) and of that refresh, and a
  scene manifest of one
  scene at a time, also on an iPad, since one reading session cannot serve two
  windows. The scene's delegate is named in code, by TextMouthAppDelegate, so
  the manifest names no configuration. project.yml leaves out Xcode's
  generated manifest, which would allow several scenes.
- The Files picker needs a declaration of WebVTT (DR27), which macOS
  provides itself. Both apps declare SubRip, TTML, and LRC, and name every
  caption type in their document types for Open In (DR24, DR25, FMT37).

Everything else is the Mac's, including the Kindle MOBI type (whose list names
.azw3 since 0.4.2, as the Mac's own does) and the KFX type, the network
settings feeds need, and the build identity.

Usage, from the repository's root or a worktree's:
    python3 -I Scripts/ios/sync-info-plist.py           write the file
    python3 -I Scripts/ios/sync-info-plist.py --check   exit 1 if it is stale
"""
import plistlib
import sys
from pathlib import Path

sys.dont_write_bytecode = True

# The Mac's plist (the source) and the iOS plist (the output), from the root.
MAC_PLIST = Path("TextMouth/Resources/Info.plist")
IOS_PLIST = Path("TextMouth/Platform/iOS/Info.plist")

# Both entry points need declared types for lists with no system type,
# the correction that travels alongside a hybrid WavPack file, and the later
# volumes of an older-named RAR set, which another app could send only if a
# declared type names them (B281).
IOS_COMPANIONS = [
    ("PLS Playlist", "com.textmouth.pls-playlist", ["pls"], "public.plain-text"),
    ("XSPF Playlist", "com.textmouth.xspf-playlist", ["xspf"], "public.xml"),
    ("WavPack Correction", "com.textmouth.wavpack-correction", ["wvc"], "public.data"),
    ("RAR Archive Volume", "com.textmouth.rar-volume",
     [f"{letter}{number:02}" for letter in "rs" for number in range(100)], "public.data"),
]

# The keys of the Mac's plist that mean nothing on iOS.
MAC_ONLY_KEYS = {
    "LSMinimumSystemVersion",
    "NSAppleEventsUsageDescription",
}

# The keys iOS needs and the Mac's plist cannot have, with their values (the
# docstring says why each is there). IOSInfoPlistTests pins both.
IOS_ONLY_KEYS = {
    # audio: a book goes on with the screen locked. fetch: the system's app refresh task, which refreshes every feed in
    # the background (FR53, phase F2), needs it.
    "UIBackgroundModes": ["audio", "fetch"],
    # The continued processing task of a spoken audio export (FR31, phase 2): one name for each export, this wildcard's
    # prefix and a UUID, which `PhoneExportBackgroundTask` registers and submits as Export is pressed. Then the feeds'
    # refresh task (`PhoneFeedRefresh.taskIdentifier`), registered as the app launches.
    "BGTaskSchedulerPermittedIdentifiers": [
        "com.textmouth.TextMouth.iOS.export.*",
        "com.textmouth.TextMouth.iOS.feeds.refresh",
    ],
    "UIApplicationSceneManifest": {"UIApplicationSupportsMultipleScenes": False},
}

# The type declarations iOS needs and the Mac's plist leaves out: WebVTT and the additional
# document types above. IOSInfoPlistTests pins them.
IOS_ONLY_DECLARATIONS = [
    {
        "UTTypeIdentifier": "org.w3.webvtt",
        "UTTypeDescription": "WebVTT Transcript",
        "UTTypeConformsTo": ["public.text"],
        "UTTypeTagSpecification": {"public.filename-extension": ["vtt"], "public.mime-type": ["text/vtt"]},
    },
]


def ios_plist(mac):
    """The iOS plist's contents, derived from the Mac's (a dict)."""
    result = {key: value for key, value in mac.items() if key not in MAC_ONLY_KEYS}

    document_types = list(mac["CFBundleDocumentTypes"])
    imported = list(mac["UTImportedTypeDeclarations"])
    for name, identifier, extensions, parent in IOS_COMPANIONS:
        document_types.append({
            "CFBundleTypeName": name, "CFBundleTypeRole": "Viewer", "LSHandlerRank": "Alternate",
            "CFBundleTypeExtensions": extensions, "LSItemContentTypes": [identifier],
        })
        imported.append({
            "UTTypeIdentifier": identifier, "UTTypeDescription": name, "UTTypeConformsTo": [parent],
            "UTTypeTagSpecification": {"public.filename-extension": extensions},
        })
    result["CFBundleDocumentTypes"] = document_types

    # The declarations only iOS has. The Mac's plist declaring one of them
    # would change the Mac's own types, which these leave as they are, and
    # would give the iPhone two declarations of one type, so stop instead.
    own = {declaration["UTTypeIdentifier"] for declaration in IOS_ONLY_DECLARATIONS}
    own.update(identifier for _, identifier, _, _ in IOS_COMPANIONS)
    clash = sorted(own & {declaration["UTTypeIdentifier"] for declaration in mac["UTImportedTypeDeclarations"]})
    if clash:
        sys.exit(f"{MAC_PLIST} declares types only iOS should declare: {', '.join(clash)}")
    imported.extend(dict(declaration) for declaration in IOS_ONLY_DECLARATIONS)
    result["UTImportedTypeDeclarations"] = imported

    # The keys only iOS has. The Mac's plist holding one of them would be a
    # mistake there, and the iOS value would hide it, so stop instead.
    clash = sorted(set(IOS_ONLY_KEYS) & set(mac))
    if clash:
        sys.exit(f"{MAC_PLIST} holds keys only iOS should have: {', '.join(clash)}")
    result.update(IOS_ONLY_KEYS)
    return result


def main():
    """Writes the iOS plist, or with --check says whether it is current."""
    with open(MAC_PLIST, "rb") as source:
        wanted = plistlib.dumps(ios_plist(plistlib.load(source)), fmt=plistlib.FMT_XML)
    if "--check" in sys.argv[1:]:
        current = IOS_PLIST.read_bytes() if IOS_PLIST.exists() else b""
        if current != wanted:
            print(f"{IOS_PLIST} is not what {MAC_PLIST} gives; run {sys.argv[0]} without --check")
            return 1
        return 0
    IOS_PLIST.write_bytes(wanted)
    return 0


if __name__ == "__main__":
    sys.exit(main())
