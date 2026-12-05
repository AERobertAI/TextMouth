// The font type TextMouth's shared code names, under one name for both apps,
// as TextMouth/Platform/PlatformTypes.swift declares the window and the view.
// It is declared with the parsers, below the app (FR76), because the PDF
// reader reads the font PDFKit gives each run of a page's text
// (`PDFTextParser`). Scripts/ios/mac-projection.py reads the alias in its
// `#if os(macOS)` branch as its Mac type, as it reads those in Platform/.
// Keep it in the form `typealias PlatformFont = NSFont`, which the script reads.

#if os(macOS)
import AppKit

/// A font: AppKit's, on the Mac.
package typealias PlatformFont = NSFont
#else
import UIKit

/// A font: UIKit's, on iOS.
package typealias PlatformFont = UIFont
#endif
