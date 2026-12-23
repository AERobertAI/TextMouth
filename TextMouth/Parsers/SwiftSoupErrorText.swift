import SwiftSoup

// The text of the one error SwiftSoup throws at its callers. The SwiftSoup module
// is built without Swift's reflection metadata (SWIFT_REFLECTION_METADATA_LEVEL =
// none, in project.yml), which the standard library reads to print an enum's case.
// Without it the error prints as "Exception" alone, so a test that fails with it
// would not say why. The debug log never prints it so: it gives the error's
// `localizedDescription`, or its domain and code, which need no metadata.
//
// The conformance is here and not in the SwiftSoup module because of how that
// module is linked: a static library gives the linker only the objects that define
// a name something uses, and nothing names a conformance that a cast finds, so
// there it was left out of the program. The apps and the test bundles load every
// object of Parsers (TEXTMOUTH_MODULES_LOAD).
//
// It needs no @retroactive: the compiler takes the two modules for one package, and refuses the attribute there.

extension SwiftSoup.Exception: CustomStringConvertible {
    /// The case with its two values, exactly as the metadata printed it: the kind of
    /// error, then the message, quoted.
    public var description: String {
        switch self {
        case .Error(let kind, let message):
            return "Error(type: SwiftSoup.ExceptionType.\(Self.name(of: kind)), Message: \(message.debugDescription))" // l10n: no (a test's failure text)
        }
    }

    /// The name of the kind's case, as the metadata gave it.
    private static func name(of kind: ExceptionType) -> String {
        switch kind {
        case .IllegalArgumentException: return "IllegalArgumentException"
        case .IOException: return "IOException" // l10n: no (a case's name)
        case .XmlDeclaration: return "XmlDeclaration"
        case .MalformedURLException: return "MalformedURLException"
        case .CloneNotSupportedException: return "CloneNotSupportedException"
        case .SelectorParseException: return "SelectorParseException"
        }
    }
}
