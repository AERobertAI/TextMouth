import Foundation
import AVFoundation
import TextMouthBase

// MARK: - Voice Quality Helpers

extension AVSpeechSynthesisVoice {
    /// Human-readable label for voice quality tier.
    /// Used in both global settings and per-book voice pickers.
    package var qualityLabel: String {
        switch quality {
        case .default:
            // Translators: Lowest voice quality tier in pickers and VoiceOver ("Samantha, Standard quality").
            return InterfaceText.line("avSpeechSynthesisVoice.qualityLabel.default", "Standard")
        case .enhanced:
            // Translators: Mid voice quality tier in pickers and VoiceOver ("Samantha, Enhanced quality").
            return InterfaceText.line("avSpeechSynthesisVoice.qualityLabel.enhanced", "Enhanced")
        case .premium:
            // Translators: Best voice quality tier in pickers and VoiceOver ("Samantha, Premium quality").
            return InterfaceText.line("avSpeechSynthesisVoice.qualityLabel.premium", "Premium")
        @unknown default:
            // Translators: Unrecognized voice quality tier in voice pickers.
            return InterfaceText.line("avSpeechSynthesisVoice.unknownQuality", "Unknown")
        }
    }
}

extension StringProtocol {
    /// Only ASCII letters. Language-tag readers check the allowed lengths separately.
    package var isASCIILetters: Bool { utf8.allSatisfy(Ascii.isLetter) }

    /// Only ASCII letters and digits, including in an extension or private subtag.
    package var isASCIIAlphanumerics: Bool { utf8.allSatisfy(Ascii.isLetterOrDigit) }

    /// How many letters and digits of any script the text holds, by which
    /// two readings of one book are weighed against each other.
    package var letterAndDigitCount: Int {
        unicodeScalars.reduce(0) { $0 + ($1.properties.isAlphabetic || $1.properties.numericType != nil ? 1 : 0) }
    }

    /// Trim both ends and make each run of whitespace one ordinary space.
    @inlinable
    package var whitespaceCollapsed: String {
        collapsingWhitespace { $0.isWhitespace }
    }

    /// Some file formats count a character as space only when all its scalars are.
    /// With a requested prefix the result may end anywhere past that prefix.
    @inlinable @inline(__always)
    func collapsingWhitespace(minimumPrefix: Int? = nil, where isWhitespace: (Character) -> Bool) -> String {
        guard let first = firstIndex(where: isWhitespace) else { return String(self) }
        var result = String(self[..<first])
        // A separator belongs between words, never at either end.
        var needsSpace = !result.isEmpty
        var appended = 0
        for character in self[index(after: first)...] {
            if isWhitespace(character) {
                needsSpace = !result.isEmpty
                continue
            }
            if needsSpace {
                result.append(" ")
                needsSpace = false
            }
            result.append(character)
            // A mark can join the space before it. Count whole characters in
            // batches and leave the last one free to combine with what follows.
            if let minimumPrefix {
                appended += 1
                if appended == minimumPrefix {
                    if result.count > minimumPrefix { break }
                    appended = 0
                }
            }
        }
        return result
    }
}

// MARK: - Parser Utilities

/// Shared utilities used across multiple document parsers.
/// Centralizes common XML/text processing to avoid duplication.
package enum ParserUtilities {

    /// Strip the namespace prefix from an XML element name.
    /// e.g. "dc:title" → "title", "opf:item" → "item"
    ///
    /// The name after the last colon (the whole name when it has none), which
    /// is what `components(separatedBy: ":").last` gives, without building an
    /// array of strings for every start and end tag of a document (6% of a
    /// DOCX import before the November 14, 2026 speed-up, H2). A name of ASCII
    /// alone, which every element name of these formats is, is cut at its
    /// last colon byte; a name with any other byte is given to Foundation as
    /// before, so a colon that a combining mark follows is never judged here.
    package static func stripNamespacePrefix(_ elementName: String) -> String {
        // The XML parser's names are bridged strings; a copy made contiguous
        // is read in place.
        var name = elementName
        name.makeContiguousUTF8()
        let cut: String?? = name.utf8.withContiguousStorageIfAvailable { bytes in
            // Beyond ASCII: the answer is Foundation's.
            guard !bytes.contains(where: { $0 >= 0x80 }) else { return nil }
            guard let colon = bytes.lastIndex(of: UInt8(ascii: ":")) else { return elementName }
            return String(decoding: bytes[(colon + 1)...], as: UTF8.self)
        }
        if let cut, let local = cut { return local }
        return elementName.components(separatedBy: ":").last ?? elementName
    }

    /// Split an archive/package reference into path and fragment parts.
    /// e.g. "chapter.html#p1" -> ("chapter.html", "p1")
    package static func splitFragment(_ reference: String) -> (path: String, fragment: String) {
        let parts = reference.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let path = String(parts.first ?? "")
        let fragment = parts.count > 1 ? String(parts[1]) : ""
        return (
            path.removingPercentEncoding ?? path,
            fragment.removingPercentEncoding ?? fragment
        )
    }

    /// Resolve a package-internal reference against the file that contains it.
    ///
    /// DAISY and EPUB references are paths inside ZIP archives or extracted
    /// package directories, so URL.standardizedFileURL is the wrong tool here:
    /// it treats paths as host filesystem URLs. This keeps paths package-relative
    /// while normalizing ".", "..", duplicate slashes, percent encoding, and
    /// optional fragments.
    package static func resolvedPackagePath(
        _ reference: String,
        relativeTo sourcePath: String,
        preserveFragment: Bool = true
    ) -> String {
        let split = splitFragment(reference)
        let sourceDirectory = (sourcePath as NSString).deletingLastPathComponent

        let combined: String
        if split.path.hasPrefix("/") {
            combined = String(split.path.drop(while: { $0 == "/" }))
        } else if split.path.isEmpty {
            combined = sourceDirectory
        } else if sourceDirectory.isEmpty {
            combined = split.path
        } else {
            combined = "\(sourceDirectory)/\(split.path)"
        }

        let normalizedPath = normalizePackagePath(combined)
        guard preserveFragment, !split.fragment.isEmpty else {
            return normalizedPath
        }
        return "\(normalizedPath)#\(split.fragment)"
    }

    /// The path, inside its package, of the file that `reference`, made in
    /// the package's file `file`, names: relative to that file's folder,
    /// with "." and ".." applied and percent escapes decoded, and from the
    /// package's top when it starts with "/". Nil when it names no file of
    /// the package: it is empty, a fragment of `file` itself, the package's
    /// own folder, or an address with a scheme of its own, such as a web
    /// page's.
    ///
    /// `resolvedPackagePath(_:relativeTo:preserveFragment:)` holds a
    /// reference that climbs too far at the package's top, so
    /// "../../../audio.mp3" becomes another file, "audio.mp3". This is for a
    /// reader that must refuse one instead.
    /// - Throws: what `outside` makes of `reference` and `file` when the
    ///   reference climbs above the package's folder, or names a file
    ///   elsewhere on this device (`file:`).
    package static func packagePath(
        of reference: String, in file: String, outside: (_ reference: String, _ file: String) -> Error
    ) throws -> String? {
        let trimmed = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        if let scheme = urlScheme(of: trimmed) {
            guard scheme == "file" else { return nil }
            throw outside(reference, file)
        }
        let path = splitFragment(trimmed).path
        guard !path.isEmpty else { return nil }

        var components = path.hasPrefix("/") ? [] : file.split(separator: "/").dropLast().map(String.init)
        for component in path.split(separator: "/") {
            switch component {
            case ".":
                continue
            case "..":
                guard components.popLast() != nil else { throw outside(reference, file) }
            default:
                components.append(String(component))
            }
        }
        return components.isEmpty ? nil : components.joined(separator: "/")
    }

    /// A leading URL scheme, lowercased. Playlists reserve one letter for
    /// a Windows drive and recognize the colon even with a combining mark.
    static func urlScheme(of reference: String, minimumLength: Int = 1, allowingMarkedColon: Bool = false) -> String? {
        guard let scheme = schemeName(in: reference, allowingMarkedColon: allowingMarkedColon),
              scheme.utf8.count >= minimumLength else { return nil }
        return scheme.lowercased()
    }

    /// A package requires a whole colon character. Return a slice so a
    /// reader checking only for a scheme need not copy or lowercase it.
    static func schemeName(in reference: String, allowingMarkedColon: Bool = false) -> Substring? {
        let bytes = reference.utf8
        guard let first = bytes.first, Ascii.isLetter(first) else { return nil }
        let scheme = bytes.prefix { byte in
            Ascii.isLetterOrDigit(byte) || byte == UInt8(ascii: "+") || byte == Ascii.dash || byte == UInt8(ascii: ".")
        }
        let colon = scheme.endIndex
        guard colon < bytes.endIndex, bytes[colon] == UInt8(ascii: ":"),
              allowingMarkedColon || reference[colon] == ":" else { return nil }
        return reference[..<colon]
    }

    /// Normalize whitespace in Markdown output:
    /// - Trim trailing whitespace from each line
    /// - Collapse 3+ consecutive blank lines down to 2
    /// - Trim leading/trailing whitespace from the whole string
    ///
    /// With `keepingBreaks` two spaces that end a line stay: they are
    /// Markdown's line break, which otherwise becomes a space between words.
    ///
    /// A line ends at each line feed. Its trailing whitespace is the run of
    /// Unicode White_Space scalars that ends it: exactly what the regular
    /// expression `\s+$` once removed line by line, since `\s` matches
    /// exactly those scalars, and every other scalar `$` treats as a line
    /// end is one of them. One pass over the text replaces a regular
    /// expression and a new string for every line (PERF25: 50 ms and 11 MB
    /// of memory per MB of Markdown).
    package static func normalizeMarkdownWhitespace(_ text: String, keepingBreaks: Bool = false) -> String {
        let scalars = text.unicodeScalars
        var result = ""
        result.reserveCapacity(text.utf8.count)
        // Blank lines in a row so far, and whether a line has been written,
        // after which each line kept begins with the line feed before it.
        var blankCount = 0
        var wroteLine = false
        var lineStart = scalars.startIndex
        while true {
            let lineEnd = text.utf8[lineStart...].firstIndex(of: UInt8(ascii: "\n")) ?? scalars.endIndex
            var contentEnd = lineEnd
            while contentEnd > lineStart {
                let previous = scalars.index(before: contentEnd)
                guard scalars[previous].properties.isWhitespace else { break }
                contentEnd = previous
            }
            // Collapse 3+ consecutive blank lines to 2
            blankCount = contentEnd == lineStart ? blankCount + 1 : 0
            if blankCount <= 2 {
                if wroteLine { result.append("\n") }
                result.append(contentsOf: Substring(scalars[lineStart..<contentEnd]))
                if keepingBreaks, blankCount == 0, scalars[contentEnd..<lineEnd].suffix(2).elementsEqual("  ".unicodeScalars) {
                    result.append("  ")
                }
                wroteLine = true
            }
            guard lineEnd < scalars.endIndex else { break }
            lineStart = scalars.index(after: lineEnd)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizePackagePath(_ path: String) -> String {
        var stack: [String] = []
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            switch component {
            case ".":
                continue
            case "..":
                if !stack.isEmpty {
                    stack.removeLast()
                }
            default:
                stack.append(String(component))
            }
        }
        return stack.joined(separator: "/")
    }
}

// MARK: - Soft Hyphens

extension ParserUtilities {

    /// `text` without its soft hyphens (U+00AD): the character itself, and
    /// every way the parser that reads the markup afterwards decodes it
    /// (`&shy;` in lower case, `&shy` when no letter or digit follows, and a
    /// numeric reference to 173 in decimal or hexadecimal, `x` in either
    /// case, with any number of leading zeros, with or without its
    /// semicolon). A publisher puts them
    /// inside words to say where a line may break; a person reading sees none
    /// in the middle of a line, and nothing that reads the words should meet
    /// one in the middle of a word. Measured on November 9, 2026, a soft
    /// hyphen left in a word:
    /// - hides the word from Search in Book (`hyphen` does not find
    ///   `hy\u{AD}phen`, nor does a regular expression);
    /// - becomes a visible hyphen in braille (dots 3-6), the rest of the
    ///   word unchanged where no contraction spans it (a cut inside a
    ///   contraction was not measured);
    /// - is spoken as the hyphen it is taken for, a longer word with a
    ///   break in it (`Scripts/agents/probes/speech-soft-hyphen-probe.swift`).
    ///
    /// One rule for every reader that uses it: the Kindle readers (a KF8
    /// book's markup and its contents' labels, and a MOBI 6 book's), so
    /// that a soft hyphen is left out in one place.
    package static func removingSoftHyphens(_ text: String) -> String {
        let bytes = Array(text.utf8)
        // The common case, no soft hyphen at all, costs one scan and no copy.
        var first: Int?
        var position = 0
        while position < bytes.count {
            if softHyphenLength(in: bytes, at: position) != nil { first = position; break }
            position += 1
        }
        guard let start = first else { return text }
        var result = Array(bytes[..<start])
        result.reserveCapacity(bytes.count)
        position = start
        while position < bytes.count {
            if let length = softHyphenLength(in: bytes, at: position) {
                position += length
            } else {
                result.append(bytes[position])
                position += 1
            }
        }
        return String(decoding: result, as: UTF8.self)
    }

    /// The length in bytes of the soft hyphen that begins at `position` in
    /// UTF-8 `bytes`, or nil when none does.
    private static func softHyphenLength(in bytes: [UInt8], at position: Int) -> Int? {
        let byte = bytes[position]
        // The character: C2 AD.
        if byte == 0xC2 { return position + 1 < bytes.count && bytes[position + 1] == 0xAD ? 2 : nil }
        guard byte == UInt8(ascii: "&"), position + 1 < bytes.count else { return nil }
        // &shy; as HTML spells it, in lower case only (&SHY; and &Shy; are no entities, and the parser keeps
        // them as text); and &shy without its semicolon when no letter or digit follows, which the parser
        // decodes too.
        if hasName(shyName, in: bytes, at: position + 1) {
            let end = position + 1 + shyName.count
            if end < bytes.count, bytes[end] == UInt8(ascii: ";") { return 1 + shyName.count + 1 }
            if end >= bytes.count || !Ascii.isLetterOrDigit(bytes[end]) { return 1 + shyName.count }
            return nil
        }
        // &#173; &#xAD; and their spellings.
        guard bytes[position + 1] == UInt8(ascii: "#") else { return nil }
        var cursor = position + 2
        var radix = 10
        if cursor < bytes.count, bytes[cursor] == UInt8(ascii: "x") || bytes[cursor] == UInt8(ascii: "X") {
            radix = 16
            cursor += 1
        }
        // The number's value is what is limited, not its digits (a reference may have any number of leading
        // zeros): a value past the soft hyphen's stays past it while the rest of the digits are read.
        var value = 0
        var digits = 0
        while cursor < bytes.count, let digit = digitValue(bytes[cursor], radix: radix) {
            value = min(value * radix + digit, 0xFFFF)
            digits += 1
            cursor += 1
        }
        guard digits > 0, value == 0xAD else { return nil }
        if cursor < bytes.count, bytes[cursor] == UInt8(ascii: ";") { cursor += 1 }
        return cursor - position
    }

    /// The name of the entity for a soft hyphen, without its semicolon.
    private static let shyName = Array("shy".utf8)

    /// Whether `name` is in `bytes` at `position`, byte for byte.
    private static func hasName(_ name: [UInt8], in bytes: [UInt8], at position: Int) -> Bool {
        guard position + name.count <= bytes.count else { return false }
        return bytes[position..<(position + name.count)].elementsEqual(name)
    }

    /// The value of the digit `byte` in `radix` (10 or 16), or nil.
    private static func digitValue(_ byte: UInt8, radix: Int) -> Int? {
        guard let digit = Ascii.hexValue(byte), digit < 10 || radix == 16 else { return nil }
        return Int(digit)
    }
}
